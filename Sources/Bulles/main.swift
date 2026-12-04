import AppKit
import RocMetal
import ScreenCaptureKit
import AVFoundation
import BullesCore

// Command-line checks, used to test the pieces without the menu bar app:
//   Bulles --transcribe <audio> [click time in ms]...   transcribe and print the bubbles
//   Bulles --element                                    describe the element under the cursor
//   Bulles --shot <file.png>                            zoomed screenshot around the cursor
let arguments = Array(CommandLine.arguments.dropFirst())

/// Text view for `--paste-check`. The test process has no Edit menu, which is what normally turns ⌘V into a paste.
final class PasteCheckTextView: NSTextView {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.contains(.command), event.charactersIgnoringModifiers == "v" {
            paste(nil)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

func finish(_ code: Int32, _ message: String? = nil) -> Never {
    if let message { FileHandle.standardError.write((message + "\n").data(using: .utf8)!) }
    exit(code)
}

let isStudio = Bundle.main.bundleIdentifier == "app.bulles.Studio"
if isStudio && arguments.first == "--snapshot" { try RocDesktop.run(); exit(0) }

if let command = arguments.first, command.hasPrefix("--") {
    Task {
        do {
            switch command {
            case "--transcribe":
                guard arguments.count >= 2 else { finish(2, "usage: --transcribe <audio> [ms]...") }
                let audio = URL(fileURLWithPath: arguments[1])
                let clicks = arguments.dropFirst(2).compactMap { Int($0) }
                let transcript = try await Pipeline.transcribe(audio: audio, language: "auto")
                var session = Session(startedAt: Date(), durationMs: transcript.words.last?.end ?? 0,
                                      annotations: clicks.enumerated().map { Annotation(index: $0 + 1, timeMs: $1) })
                Pipeline.apply(transcript.words, language: transcript.language, to: &session)
                print("langue: \(transcript.language ?? "?")  mots: \(transcript.words.count)")
                print(MarkdownExporter.render(session, folder: audio.deletingLastPathComponent()))
            case "--stream":
                // Sends a 16 kHz mono 16-bit WAV at real-time pace and prints what the service answers.
                guard arguments.count >= 2 else { finish(2, "usage: --stream <wav> [language|auto] (needs the key)") }
                let pcm = try Data(contentsOf: URL(fileURLWithPath: arguments[1])).dropFirst(44)
                let language = arguments.count >= 3 && arguments[2] != "auto" ? arguments[2] : nil
                let selection = SpeechSelection(language: language ?? "auto")
                guard let key = KeyStore.key(for: selection.provider) else { throw Pipeline.MissingKey(provider: selection.provider) }
                let stream = selection.stream(key: key)
                stream.onWords = { print(Segmenter.text($0)) }
                (stream as? AssemblyAIStream)?.onRaw = { print(String($0.prefix(Int(ProcessInfo.processInfo.environment["RAW_WIDTH"] ?? "300") ?? 300))) }
                stream.onState = { print("state: \($0)") }
                // Extra arguments are click times in ms: print how the bubbles fill up as words arrive.
                let clicks = arguments.dropFirst(3).compactMap { Int($0) }
                if !clicks.isEmpty {
                    (stream as? AssemblyAIStream)?.onRaw = nil
                    let started = Date()
                    var last = ""
                    stream.onWords = { words in
                        let now = Int(Date().timeIntervalSince(started) * 1000)
                        let pieces = Segmenter.split(words: words, clicksMs: clicks.filter { $0 <= now })
                        let line = pieces.bubbles.map { "[" + Segmenter.text($0) + "]" }.joined(separator: " ") + " | " + Segmenter.text(pieces.rest)
                        if line != last { print("\(now) ms  \(line)"); last = line }
                    }
                }
                stream.start()
                var offset = pcm.startIndex
                while offset < pcm.endIndex {
                    let end = min(offset + 3200, pcm.endIndex)
                    stream.send(Data(pcm[offset..<end]))
                    offset = end
                    try await Task.sleep(nanoseconds: 100_000_000)
                }
                // A second of silence so that the last turn can end.
                for _ in 0..<10 {
                    stream.send(Data(count: 3200))
                    try await Task.sleep(nanoseconds: 100_000_000)
                }
                let words = await stream.finish(timeout: 8)
                print("final: \(words.map { Segmenter.text($0) } ?? "<stream failed>")")
                print("times: \(words?.map { "\($0.text)@\($0.start)" }.joined(separator: " ") ?? "")")
            case "--screen-status":
                do {
                    let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                    print(content.displays.isEmpty ? "no display available" : "authorized")
                } catch {
                    if SpecMovie.permissionError(error) == .screen { finish(1, "screen recording permission required") }
                    throw error
                }
            case "--annotation-index":
                guard arguments.count >= 2 else { finish(2, "missing sessions directory") }
                struct Index: Decodable {
                    struct Mark: Decodable { let timeMs: Int }
                    let annotations: [Mark]
                }
                let root = URL(fileURLWithPath: arguments[1])
                let folders = arguments.count > 2 ? Array(arguments.dropFirst(2)) : try FileManager.default.contentsOfDirectory(atPath: root.path)
                for name in folders where !name.contains("/") && !name.contains("\t") && !name.contains("\n") {
                    let url = root.appendingPathComponent(name).appendingPathComponent("session.json")
                    if let data = try? Data(contentsOf: url), let index = try? JSONDecoder().decode(Index.self, from: data) {
                        print(name + "\t" + index.annotations.map { String($0.timeMs) }.joined(separator: ","))
                    }
                }
            case "--mic-status":
                let status = AVCaptureDevice.authorizationStatus(for: .audio)
                switch status {
                case .authorized: print("authorized")
                case .denied: print("denied")
                case .restricted: print("restricted")
                case .notDetermined: print("notDetermined")
                @unknown default: print("unknown")
                }
            case "--mic":
                // Records two seconds with the app's own capture code, only if the microphone is already allowed.
                guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else { finish(3, "microphone not authorized for this process") }
                guard arguments.count >= 2 else { finish(2, "usage: --mic <out.wav>") }
                let capture = AudioCapture()
                var chunks = 0
                var spectra = 0
                var loudest: Float = 0
                capture.onChunk = { _ in chunks += 1 }
                capture.onSpectrum = { spectra += 1; loudest = max(loudest, $0.max() ?? 0) }
                try capture.start(to: URL(fileURLWithPath: arguments[1]))
                try await Task.sleep(nanoseconds: 2_000_000_000)
                let clock = capture.timeMs
                let duration = capture.stop()
                try await Task.sleep(nanoseconds: 100_000_000)
                print("clock \(clock) ms, audio \(duration) ms, chunks \(chunks), waveform updates \(spectra), loudest band \(loudest)")
            case "--hud-controls-check":
                // Exercise the Metal canvas, Roc event loop and native callbacks without recording.
                let hud = await MainActor.run {
                    let hud = HUDController()
                    hud.model.remembersExpansion = false
                    hud.model.phase = .recording
                    hud.model.expanded = false
                    hud.model.penAvailable = true
                    hud.model.onAnnotate = { [weak hud] in hud?.model.inspecting.toggle() }
                    hud.model.onStop = { [weak hud] in hud?.model.phase = .done }
                    hud.show()
                    return hud
                }
                func click(_ x: CGFloat) async throws {
                    try await Task.sleep(nanoseconds: 300_000_000)
                    await MainActor.run {
                        guard let w = NSApp.windows.first(where: { $0.isVisible && $0.frame == hud.frame }) else { finish(1,"panel missing") }
                        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                            let event = NSEvent.mouseEvent(with: type, location: CGPoint(x: x,y: w.frame.height-50),
                                modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber,
                                context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
                            w.sendEvent(event)
                        }
                    }
                    try await Task.sleep(nanoseconds: 300_000_000)
                }
                try await Task.sleep(nanoseconds: 300_000_000)
                let original = await MainActor.run { hud.frame }
                try await click(60)
                guard await MainActor.run(body: { hud.model.expanded && hud.frame.maxY == original.maxY }) else { finish(1,"details did not open in place") }
                await MainActor.run { hud.model.rest = "Une transcription qui change pendant le survol et le clic." }
                try await click(60)
                guard await MainActor.run(body: { !hud.model.expanded && hud.frame.maxY == original.maxY && hud.frame.height > original.height }) else { finish(1,"details did not close in place") }
                let spoken = await MainActor.run { hud.frame }
                await MainActor.run {
                    hud.model.bubbles.append(HUDModel.Bubble(id: 1,label: "Preview",imageURL: Bundle.main.url(forResource: "AppIcon",withExtension: "icns")))
                }
                try await Task.sleep(nanoseconds: 450_000_000)
                guard await MainActor.run(body: { hud.frame.height == spoken.height + 56 && hud.frame.maxY == original.maxY }) else { finish(1,"preview did not enlarge panel") }
                await MainActor.run { hud.model.bubbles.removeAll(); hud.model.rest = "" }
                try await Task.sleep(nanoseconds: 450_000_000)
                guard await MainActor.run(body: { hud.frame == original }) else { finish(1,"empty panel did not shrink") }
                try await click(166)
                guard await MainActor.run(body: { hud.model.inspecting }) else { finish(1,"pen action missing") }
                try await click(273)
                guard await MainActor.run(body: { hud.model.phase == .done }) else { finish(1,"stop action missing") }
                print("Speech and thumbnail resized the anchored panel; clearing them restored its original frame. Details, pen and stop callbacks received.")
            case "--hud-live":
                // Shows the real floating panel and fills it like a session would, to check its look and
                // to catch freezes: a watchdog reports when the main thread stops answering.
                //   --hud-live [audio.wav] [expanded] [move]   the audio drives the waveform; "expanded" shows
                //   the full panel instead of the small bar; "move" jumps between screens
                let watchdog = Watchdog(limit: 2.5)
                watchdog.onFreeze = { finish(9, "FROZEN: the main thread stopped answering") }
                var samples: [Float] = []
                if let path = arguments.dropFirst().first(where: { $0.hasSuffix(".wav") }) {
                    let pcm = try Data(contentsOf: URL(fileURLWithPath: path)).dropFirst(44)
                    samples = pcm.withUnsafeBytes { raw in raw.bindMemory(to: Int16.self).map { Float($0) / 32768 } }
                }
                await MainActor.run {
                    NSApplication.shared.setActivationPolicy(.accessory)
                    watchdog.start()
                    let hud = HUDController()
                    hud.model.remembersExpansion = false
                    hud.model.reset()
                    hud.model.expanded = arguments.contains("expanded")
                    hud.model.penAvailable = arguments.contains("pen")
                    hud.model.live = .live
                    hud.model.annotateShortcut = "⌃⌥B"
                    hud.model.recordShortcut = "⌃⌥R"
                    hud.show()
                    let sample = NSImage(size: NSSize(width: 640, height: 360), flipped: false) { rect in
                        NSGradient(starting: .systemTeal, ending: .systemIndigo)?.draw(in: rect, angle: 30)
                        return true
                    }
                    let spectrum = Spectrum(bandCount: 24)
                    var position = 0
                    Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { _ in
                        guard samples.count > 1024 else { return }
                        position = (position + 800) % (samples.count - 1024)
                        samples.withUnsafeBufferPointer {
                            hud.feed.push(spectrum.bands($0.baseAddress! + position, count: 1024, sampleRate: 16_000))
                        }
                    }
                    let phrase = "Ce bouton est beaucoup trop petit, il faut vraiment l'agrandir et changer sa couleur parce que là on ne le voit pas du tout.".split(separator: " ")
                    var step = 0
                    Timer.scheduledTimer(withTimeInterval: 0.12, repeats: true) { _ in
                        step += 1
                        hud.model.seconds = step / 8
                        if step % 4 == 0 { hud.model.blink.toggle() }
                        let spoken = phrase.prefix(step % 26).joined(separator: " ")
                        if step % 26 == 6 { hud.model.inspecting = true }
                        if step % 26 == 10 {
                            hud.model.inspecting = false
                            hud.model.bubbles.append(HUDModel.Bubble(id: hud.model.bubbles.count + 1, label: "Bouton « Envoyer » — Google Chrome"))
                        }
                        if step % 26 == 14, let last = hud.model.bubbles.indices.last {
                            hud.model.bubbles[last].image = sample
                        }
                        if let last = hud.model.bubbles.indices.last, step % 26 >= 10 {
                            hud.model.bubbles[last].text = spoken
                            hud.model.rest = ""
                        } else {
                            hud.model.rest = spoken
                        }
                        hud.model.revision += 1
                        if arguments.contains("toggle"), step % 9 == 0 { hud.model.expanded.toggle() }
                        if arguments.contains("move"), step % 20 == 0, NSScreen.screens.count > 1 {
                            let target = NSScreen.screens[(step / 20) % NSScreen.screens.count].visibleFrame
                            hud.move(to: CGPoint(x: target.midX - 200, y: target.maxY - 40))
                        }
                        // The frame in screen-capture coordinates (origin at the top left of the main display).
                        if step % 10 == 0 {
                            let frame = hud.frame
                            let mainHeight = NSScreen.screens.first?.frame.height ?? 0
                            print("FRAME \(Int(frame.minX)),\(Int(mainHeight - frame.maxY)),\(Int(frame.width)),\(Int(frame.height))")
                            fflush(stdout)
                        }
                        if step == 110 {
                            hud.model.phase = .done
                            hud.model.notice = "Copié dans le presse-papiers"
                        }
                        if step == 135 {
                            print("OK: \(hud.model.bubbles.count) bubbles, panel \(NSStringFromRect(hud.frame))")
                            finish(0)
                        }
                    }
                }
                try await Task.sleep(nanoseconds: 60_000_000_000)
            case "--paste-provider-key":
                let provider = SpeechSelection.provider
                guard let value = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !value.isEmpty, !value.contains(where: { $0.isWhitespace }), KeyStore.save(value, for: provider)
                else { finish(1, "Key unavailable") }
                print(provider.name)
            case "--session-action":
                guard arguments.count == 3 else { finish(2, "invalid arguments") }
                let folder = URL(fileURLWithPath: arguments[2]).standardizedFileURL
                let root = ProcessInfo.processInfo.environment["BULLES_SESSIONS"].map { URL(fileURLWithPath: $0) } ?? SessionStore.root
                guard folder.resolvingSymlinksInPath().deletingLastPathComponent().path == root.resolvingSymlinksInPath().path,
                      let session = SessionStore.load(folder) else { finish(2, "invalid session") }
                switch arguments[1] {
                case "trash": try FileManager.default.trashItem(at: folder, resultingItemURL: nil)
                case "text", "images": Pipeline.copy(Pipeline.clip(of: session, in: folder), arguments[1] == "text" ? .text : .images)
                default: finish(2, "invalid action")
                }
            case "--copy-check":
                // Copies a finished session to a private clipboard, as the app does, and lists what it holds.
                guard arguments.count >= 2 else { finish(2, "usage: --copy-check <session folder>") }
                let folder = URL(fileURLWithPath: arguments[1])
                let decoder = JSONDecoder()
                decoder.dateDecodingStrategy = .iso8601
                let session = try decoder.decode(Session.self, from: Data(contentsOf: folder.appendingPathComponent("session.json")))
                let pasteboard = NSPasteboard(name: NSPasteboard.Name("app.bulles.check"))
                let clip = Pipeline.clip(of: session, in: folder)
                for (name, part) in [("text", Pipeline.Part.text), ("images", Pipeline.Part.images)] {
                    Pipeline.copy(clip, part, to: pasteboard)
                    for (i, item) in (pasteboard.pasteboardItems ?? []).enumerated() {
                        let value = item.string(forType: .fileURL) ?? "\(item.string(forType: .string)?.count ?? 0) characters, html: \(item.string(forType: .html)?.count ?? 0)"
                        print("\(name) copy, item \(i): \(item.types.map(\.rawValue).joined(separator: ", "))  →  \(value.suffix(60))")
                    }
                }
                pasteboard.releaseGlobally()
            case "--recent":
                // Lists the saved sessions as the menu does.
                let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Bulles")
                for entry in SessionStore.recent(in: root, limit: 12) {
                    print("\(entry.folder.lastPathComponent)  |  \(SessionStore.title(of: entry.session))  |  images: \(Pipeline.clip(of: entry.session, in: entry.folder).images.count)")
                }
            case "--icon":
                // Writes the app icon (1024 px) and, with a second path, the menu bar glyph enlarged for checking.
                guard arguments.count >= 2 else { finish(2, "usage: --icon <icon.png> [glyph.png]") }
                try Mascot.appIcon().representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: arguments[1]))
                if arguments.count >= 3 {
                    // The glyph at its real size (18 points, 36 pixels), shown black on white then white on dark.
                    let glyph = Mascot.menuBarImage()
                    let canvas = NSImage(size: NSSize(width: 120, height: 34), flipped: false) { rect in
                        NSColor.white.setFill()
                        CGRect(x: 0, y: 0, width: 60, height: 34).fill()
                        NSColor(white: 0.12, alpha: 1).setFill()
                        CGRect(x: 60, y: 0, width: 60, height: 34).fill()
                        glyph.draw(in: CGRect(x: 30 - glyph.size.width / 2, y: 8, width: glyph.size.width, height: glyph.size.height))
                        let white = NSImage(size: glyph.size, flipped: false) { area in
                            glyph.draw(in: area)
                            NSColor.white.set()
                            area.fill(using: .sourceIn)
                            return true
                        }
                        white.draw(in: CGRect(x: 90 - glyph.size.width / 2, y: 8, width: glyph.size.width, height: glyph.size.height))
                        return true
                    }
                    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 480, pixelsHigh: 136, bitsPerSample: 8,
                                                  samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                  colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
                    NSGraphicsContext.saveGraphicsState()
                    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
                    // Render at 2x like a Retina menu bar, then enlarge without smoothing to see the real pixels.
                    let retina = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 240, pixelsHigh: 68, bitsPerSample: 8,
                                                  samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                  colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
                    let outer = NSGraphicsContext.current
                    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: retina)
                    canvas.draw(in: CGRect(x: 0, y: 0, width: 240, height: 68))
                    NSGraphicsContext.current = outer
                    NSGraphicsContext.current?.imageInterpolation = .none
                    retina.draw(in: CGRect(x: 0, y: 0, width: 480, height: 136))
                    NSGraphicsContext.restoreGraphicsState()
                    try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: arguments[2]))
                }
                print("saved")
            case "--sessions-window":
                await MainActor.run { StudioWindow.show() }
            case "--pen-check":
                guard arguments.count == 2 else { finish(2, "usage: --pen-check <output directory>") }
                let folder = URL(fileURLWithPath: arguments[1])
                let (overlay, board, gestures) = try await MainActor.run {
                    guard let screen = NSScreen.main else { throw Capture.Failure.noDisplay }
                    let board = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
                    board.isReleasedWhenClosed = false
                    board.backgroundColor = .darkGray
                    board.orderFrontRegardless()
                    let overlay = OverlayController()
                    var gestures: [[CGPoint]] = []
                    overlay.show(onStroke: { gestures.append($0) })
                    guard let window = NSApp.windows.first(where: { overlay.windowIDs.contains(CGWindowID($0.windowNumber)) && $0.frame == screen.frame }) else { throw Capture.Failure.noDisplay }
                    for offset in [0.0, 160.0] {
                        for i in 0...32 {
                            let angle = Double(i) * .pi / 16
                            let location = CGPoint(x: screen.frame.width / 2 + offset + 50 * cos(angle), y: screen.frame.height / 2 + 25 * sin(angle))
                            let type: NSEvent.EventType = i == 0 ? .leftMouseDown : i == 32 ? .leftMouseUp : .leftMouseDragged
                            let event = NSEvent.mouseEvent(with: type, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: i, clickCount: 1, pressure: 1)!
                            window.sendEvent(event)
                        }
                    }
                    return (overlay, board, gestures)
                }
                guard gestures.count == 2, gestures.allSatisfy({ $0.count >= 30 }) else { finish(1, "Both strokes must reach the overlay") }
                // Check the composited pen window itself. Capture.shot draws its own
                // annotation afterwards and can succeed even when the live pen is blank.
                let ids = await MainActor.run { overlay.windowIDs }
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                guard let endpoint = gestures.last?.last,
                      let window = content.windows.first(where: { ids.contains($0.windowID) && $0.frame.contains(endpoint) }) else {
                    finish(1, "Pen window unavailable")
                }
                let filter = SCContentFilter(desktopIndependentWindow: window)
                let config = SCStreamConfiguration()
                config.width = Int(window.frame.width)
                config.height = Int(window.frame.height)
                config.showsCursor = false
                let region = CGRect(x: endpoint.x-window.frame.minX-112, y: endpoint.y-window.frame.minY-36, width: 124, height: 72)
                var visible = false
                for _ in 0..<12 {
                    let frame = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
                    if let crop = frame.cropping(to: region) {
                        let bitmap = NSBitmapImageRep(cgImage: crop)
                        var inkPixels = 0
                        for y in 0..<bitmap.pixelsHigh {
                            for x in 0..<bitmap.pixelsWide {
                                guard let c = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                                if c.alphaComponent > 0.6 && c.redComponent > 0.65 && c.redComponent-c.greenComponent > 0.35 { inkPixels += 1 }
                            }
                        }
                        if inkPixels > 120 {
                            try bitmap.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent("live-ink.png"))
                            print("Visible pen window: \(inkPixels) ink pixels around the drawn loop")
                            visible = true
                            break
                        }
                    }
                    try await Task.sleep(nanoseconds: 50_000_000)
                }
                guard visible else { finish(1, "The live pen window has no visible stroke") }
                for (index, points) in gestures.enumerated() {
                    let ids = await MainActor.run { overlay.windowIDs }
                    try await Capture.shot(cursor: points[0], element: nil, badge: index + 1, zoom: 2, hideOwnWindows: false, overlayWindows: ids, stroke: points, to: folder.appendingPathComponent("0\(index + 1).png"))
                }
                await MainActor.run { overlay.hide(); board.close() }
                print("Two gestures, two cropped captures")
            case "--self-check":
                // Annotates Bulles's own floating panel as the app would: shows the panel and the highlight,
                // reads the element under the panel's text, and takes the screenshot.
                guard arguments.count >= 2, AXIsProcessTrusted() else { finish(3, "usage: --self-check <out.png> (needs accessibility)") }
                let watchdog = Watchdog(limit: 3)
                watchdog.onFreeze = { finish(9, "FROZEN: the main thread stopped answering") }
                let (point, overlayWindows, overlay, panel): (CGPoint, Set<CGWindowID>, OverlayController, HUDController) = await MainActor.run {
                    NSApplication.shared.setActivationPolicy(.accessory)
                    watchdog.start()
                    let hud = HUDController()
                    hud.model.remembersExpansion = false
                    hud.model.reset()
                    hud.model.expanded = false
                    hud.model.rest = "Texte de test dans le panneau de Bulles."
                    hud.show()
                    let overlay = OverlayController()
                    overlay.show()
                    return (.zero, overlay.windowIDs, overlay, hud)
                }
                try await Task.sleep(nanoseconds: 1_000_000_000)
                let textPoint: CGPoint = await MainActor.run {
                    let frame = panel.frame
                    let mainHeight = NSScreen.screens.first?.frame.height ?? 0
                    return CGPoint(x: frame.minX + 60, y: mainHeight - frame.maxY + 62)
                }
                _ = point
                let found: (ElementInfo, CGRect?)? = await withCheckedContinuation { continuation in
                    DispatchQueue(label: "check").async {
                        guard let element = AX.element(at: textPoint) else { return continuation.resume(returning: nil) }
                        continuation.resume(returning: (AX.describe(element), AX.frame(element)))
                    }
                }
                guard let (info, frame) = found else { finish(1, "no element found in the panel") }
                print("element: \(info.app) | \(info.role) | \(info.name ?? info.value ?? "-") | window: \(info.windowTitle ?? "-") | own process: \(info.app == ProcessInfo.processInfo.processName)")
                await MainActor.run { overlay.update(frame: frame, label: "test du surlignage") }
                try await Task.sleep(nanoseconds: 300_000_000)
                try await Capture.shot(cursor: textPoint, element: frame, badge: 1, zoom: 4,
                                       hideOwnWindows: false, overlayWindows: overlayWindows, to: URL(fileURLWithPath: arguments[1]))
                print("saved")
            case "--delete-check":
                // Deletes a made-up recording through the window's own code, in a temporary folder.
                let root = FileManager.default.temporaryDirectory.appendingPathComponent("bulles-delete-check-\(UUID().uuidString)")
                for name in ["2026-01-01_10-00-00", "2026-01-01_11-00-00"] {
                    let folder = root.appendingPathComponent(name)
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    _ = try Pipeline.write(Session(startedAt: Date(), durationMs: 1000, rest: name), to: folder)
                }
                let model = SessionsModel(root: root)
                model.reload()
                let before = model.entries.map(\.id)
                let trashed = model.delete(model.entries[0])
                let onDisk = try FileManager.default.contentsOfDirectory(atPath: root.path)
                print("before \(before) | after \(model.entries.map(\.id)) | selected \(model.selection ?? "-") | on disk \(onDisk) | in trash \(trashed.map { FileManager.default.fileExists(atPath: $0.path) } ?? false)")
                if let trashed { try FileManager.default.removeItem(at: trashed) }
                try FileManager.default.removeItem(at: root)
            case "--media-check":
                let fm = FileManager.default
                let root = fm.temporaryDirectory.appendingPathComponent("bulles-retention-" + UUID().uuidString)
                defer { try? fm.removeItem(at: root) }
                let now = Date()
                for (name, age) in [("recent", 1), ("old", 9)] {
                    let folder = root.appendingPathComponent(name)
                    try fm.createDirectory(at: folder, withIntermediateDirectories: true)
                    let note = Annotation(index: 1, timeMs: 0, screenshot: "01.png", text: "Dictée.")
                    let session = Session(startedAt: now.addingTimeInterval(Double(-age) * 86400), durationMs: 1000, annotations: [note])
                    for file in ["01.png","audio.wav","ecran.mov","spec.md","keep.png"] {
                        try Data("fixture".utf8).write(to: folder.appendingPathComponent(file))
                    }
                    _ = try Pipeline.write(session, to: folder)
                }
                guard SessionStore.cleanImages(in: root, retention: .week, now: now) == 1,
                      fm.fileExists(atPath: root.appendingPathComponent("recent/01.png").path) else { finish(1,"incorrect image expiry") }
                SessionStore.purgeMedia(in: root)
                for name in ["old","recent"] {
                    let folder = root.appendingPathComponent(name)
                    guard let session = SessionStore.load(folder),
                          Pipeline.clip(of: session, in: folder).text == "Dictée.",
                          ["ecran.mov","spec.md","session.md","keep.png"].allSatisfy({ fm.fileExists(atPath: folder.appendingPathComponent($0).path) }),
                          ["audio.wav","01.png"].allSatisfy({ !fm.fileExists(atPath: folder.appendingPathComponent($0).path) })
                    else { finish(1,"incorrect purge") }
                }
                print("Image expiry and explicit purge verified in two temporary sessions.")
            case "--audio-check":
                // Applies each audio retention rule to made-up recordings in a temporary folder.
                let root = FileManager.default.temporaryDirectory.appendingPathComponent("bulles-audio-check-\(UUID().uuidString)")
                let now = Date()
                func make(_ name: String, hoursAgo: Double, transcribed: Bool, failed: Bool = false) throws {
                    let folder = root.appendingPathComponent(name)
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    try Data(count: 1000).write(to: folder.appendingPathComponent("audio.wav"))
                    guard transcribed else { return }
                    var session = Session(startedAt: now.addingTimeInterval(-hoursAgo * 3600), durationMs: 1000, rest: name)
                    if failed { session.transcriptionError = "échec" }
                    _ = try Pipeline.write(session, to: folder)
                }
                for retention in AudioRetention.allCases {
                    try make("recent", hoursAgo: 1, transcribed: true)
                    try make("two-days", hoursAgo: 48, transcribed: true)
                    try make("ten-days", hoursAgo: 240, transcribed: true)
                    try make("old-failed", hoursAgo: 240, transcribed: true, failed: true)
                    try make("old-interrupted", hoursAgo: 240, transcribed: false)
                    let result = SessionStore.cleanAudio(in: root, retention: retention, now: now)
                    let kept = try FileManager.default.contentsOfDirectory(atPath: root.path).sorted()
                        .filter { FileManager.default.fileExists(atPath: root.appendingPathComponent($0).appendingPathComponent("audio.wav").path) }
                    let texts = try FileManager.default.contentsOfDirectory(atPath: root.path)
                        .filter { FileManager.default.fileExists(atPath: root.appendingPathComponent($0).appendingPathComponent("session.md").path) }.count
                    print("\(retention.rawValue): deleted \(result.files) (\(result.bytes) bytes), audio kept in \(kept), texts still there: \(texts)")
                    try FileManager.default.removeItem(at: root)
                }
            case "--paste-check":
                // Checks the "⌘V gives text then images" mechanism inside a window of its own: copies a
                // made-up session, presses ⌘V once like a user, and looks at what arrived in the text view.
                // The user's clipboard is saved first and put back at the end.
                guard AXIsProcessTrusted() else { finish(3, "needs accessibility") }
                let outcome: String = try await withCheckedThrowingContinuation { continuation in
                    DispatchQueue.main.async {
                        let general = NSPasteboard.general
                        let saved: [[(NSPasteboard.PasteboardType, Data)]] = (general.pasteboardItems ?? []).map { item in
                            item.types.compactMap { type in item.data(forType: type).map { (type, $0) } }
                        }
                        func restore() {
                            general.clearContents()
                            general.writeObjects(saved.map { pairs in
                                let item = NSPasteboardItem()
                                for (type, data) in pairs { item.setData(data, forType: type) }
                                return item
                            })
                        }
                        do {
                            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("bulles-paste-check-\(UUID().uuidString)")
                            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                            let png = Mascot.appIcon(side: 64).representation(using: .png, properties: [:])!
                            try png.write(to: folder.appendingPathComponent("01.png"))
                            try png.write(to: folder.appendingPathComponent("02.png"))
                            let clip = Pipeline.Clip(text: "Texte de test Bulles", html: nil,
                                                     images: [folder.appendingPathComponent("01.png"), folder.appendingPathComponent("02.png")])

                            let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 360, height: 160), styleMask: [.titled],
                                                  backing: .buffered, defer: false)
                            window.title = "Test de collage Bulles (se ferme tout seul)"
                            let textView = PasteCheckTextView(frame: CGRect(x: 0, y: 0, width: 360, height: 160))
                            textView.isRichText = true
                            textView.importsGraphics = true
                            window.contentView = textView
                            window.level = .floating
                            window.center()
                            NSApp.activate(ignoringOtherApps: true)
                            window.makeKeyAndOrderFront(nil)
                            window.makeFirstResponder(textView)
                            let focused = { NSApp.isActive && window.isKeyWindow && window.firstResponder === textView }
                            Paster.canSend = focused

                            let followUp = PasteFollowUp()
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                                guard focused() else {
                                    window.close()
                                    try? FileManager.default.removeItem(at: folder)
                                    continuation.resume(returning: "SKIPPED: the test window could not take the keyboard focus; nothing was pasted")
                                    return
                                }
                                Pipeline.copy(clip, .text)
                                followUp.arm(clip)
                                // The one ⌘V a user would press, sent as a real keystroke. The follow-up paste is then
                                // done by calling the text view directly.
                                Paster.sendOverride = { textView.paste(nil) }
                                Paster.canSend = { true }
                                Paster.sendPaste(asUser: true)
                                DispatchQueue.main.asyncAfter(deadline: .now() + 3.2) {
                                    var attachments = 0
                                    let storage = textView.textStorage!
                                    storage.enumerateAttribute(.attachment, in: NSRange(location: 0, length: storage.length)) { value, _, _ in
                                        if value != nil { attachments += 1 }
                                    }
                                    let text = storage.string.replacingOccurrences(of: "\u{FFFC}", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
                                    let clipboardIsText = general.string(forType: .string) == clip.text
                                    followUp.disarm()
                                    window.close()
                                    restore()
                                    try? FileManager.default.removeItem(at: folder)
                                    continuation.resume(returning: "text pasted: \"\(text)\" | images pasted: \(attachments) of 2 | clipboard back to the text afterwards: \(clipboardIsText) | still focused at the end: \(focused()) | paste keystrokes sent: \(Paster.sent) (1 by the test, 1 by the follow-up)")
                                }
                            }
                        } catch {
                            restore()
                            continuation.resume(throwing: error)
                        }
                    }
                }
                print(outcome)
            case "--hit-debug":
                // Explains the element lookup at the cursor, without and then with the highlight windows on screen.
                print("without the highlight:\n" + AX.diagnose(at: AX.cursor()))
                let overlay: OverlayController = await MainActor.run {
                    let overlay = OverlayController()
                    overlay.show()
                    return overlay
                }
                try await Task.sleep(nanoseconds: 500_000_000)
                let report: String = await withCheckedContinuation { continuation in
                    DispatchQueue(label: "check").async { continuation.resume(returning: AX.diagnose(at: AX.cursor())) }
                }
                print("with the highlight:\n" + report)
                await MainActor.run { overlay.hide() }
            case "--element":
                guard AXIsProcessTrusted() else { finish(3, "accessibility permission missing for this process") }
                guard let element = AX.element(at: AX.cursor()) else { finish(1, "no element under the cursor") }
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
                print(String(data: try encoder.encode(AX.describe(element)), encoding: .utf8)!)
            case "--shot":
                guard arguments.count >= 2 else { finish(2, "usage: --shot <file.png>") }
                let cursor = AX.cursor()
                let frame = AXIsProcessTrusted() ? AX.element(at: cursor).flatMap(AX.frame) : nil
                try await Capture.shot(cursor: cursor, element: frame, badge: 1, zoom: 2,
                                       hideOwnWindows: true, overlayWindows: [],
                                       to: URL(fileURLWithPath: arguments[1]))
                print("saved \(arguments[1])")
            default:
                finish(2, "unknown command \(command)")
            }
            finish(0)
        } catch {
            finish(1, error.localizedDescription)
        }
    }
    // Commands that show windows need the real application loop: without it, macOS does not
    // serve accessibility requests about those windows.
    if ["--pen-check", "--self-check", "--hud-controls-check", "--hud-live", "--sessions-window", "--paste-check", "--hit-debug"].contains(command) {
        NSApplication.shared.setActivationPolicy(.accessory)
        NSApplication.shared.run()
    }
    RunLoop.main.run()
}

let application = NSApplication.shared
let delegate = AppDelegate()
application.delegate = delegate
if isStudio {
    try RocDesktop.run()
} else {
    application.setActivationPolicy(.accessory)
    application.run()
}
