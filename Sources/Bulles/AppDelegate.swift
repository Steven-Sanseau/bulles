@preconcurrency import AppKit
import AVFoundation
import BullesCore
import Carbon.HIToolbox

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private var movie: SpecMovie?
    private var starting = false
    private var videoSpec = false
    private final class Drag {
        let origin: CGPoint
        var point: CGPoint
        var releasedAt: Int?
        var levels: [(element: AXUIElement, frame: CGRect, label: String)]?
        init(_ point: CGPoint) { origin = point; self.point = point }
    }
    private var drag: Drag?
    private var hoverGeneration = 0
    private let capture = AudioCapture()
    private let hud = HUDController()
    private let watchdog = Watchdog()
    private let overlay = OverlayController()
    private let tap = InspectTap()
    private let settings = SettingsWindowController()
    private let followUp = PasteFollowUp()
    private lazy var sessions: SessionsWindowController = {
        let controller = SessionsWindowController(root: sessionsRoot)
        controller.model.onTextCopied = { [weak self] clip in self?.followUp.arm(clip) }
        return controller
    }()
    private let axQueue = DispatchQueue(label: "app.bulles.ax")
    private let sessionsRoot = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Bulles")

    // Current session.
    private var sessionDir: URL?
    private var startedAt = Date()
    private var annotations: [Annotation] = []
    private var pending: [Task<Void, Never>] = []
    private var processing = false
    private var clock: Timer?
    /// Live transcription of the current session, and the words it has heard so far.
    private var stream: LiveSpeech?
    private var recordingSpeech: SpeechSelection?
    private var liveWords: [Word] = []

    // Annotation mode.
    private var inspecting = false
    private var hoverTimer: Timer?
    private var hoverBusy = false
    /// The hovered element, followed by the parents chosen with the up arrow.
    private var chain: [AXUIElement] = []
    private var currentFrame: CGRect?
    private var currentLabel: String?

    /// Changes each time the panel gets new content, so that a delayed "hide" only closes what it was meant for.
    private var panelGeneration = 0
    private var lastDir: URL?
    private var lastError: String?

    private static let menuBarLogo: NSImage = {
        let image = Mascot.menuBarImage()
        image.accessibilityDescription = "Bulles"
        return image
    }()
    private static let hint = "glisser = parent  ·  esc"

    func applicationDidFinishLaunching(_ notification: Notification) {
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        refreshStatus()
        DispatchQueue.global(qos: .utility).async { SessionStore.cleanAudio() }

        settings.model.applyShortcuts = { [weak self] in self?.registerHotKeys() ?? [:] }
        let accepted = registerHotKeys()
        if accepted.values.contains(false) {
            lastError = "Un raccourci est déjà pris par une autre app : change-le dans les réglages."
        }
        // Without the permissions nothing works, so show where to grant them straight away.
        if !settings.model.allGranted || accepted.values.contains(false) { settings.show() }

        // If the app ever freezes while recording, close the microphone and quit rather than
        // keep listening with a panel that no longer answers.
        watchdog.onFreeze = { [weak self] in
            guard let self, self.capture.isRecording else { return }
            _ = self.capture.stop()
            self.stream?.cancel()
            FileHandle.standardError.write("frozen while recording: microphone closed, quitting\n".data(using: .utf8)!)
            exit(3)
        }
        watchdog.start()

        hud.model.onStop = { [weak self] in self?.toggleRecording() }
        hud.model.onAnnotate = { [weak self] in self?.toggleInspect() }
        hud.model.onHide = { [weak self] in self?.hud.hide() }
        hud.model.onShowSessions = { [weak self] in
            guard let self else { return }
            self.hud.hide()
            self.sessions.show(selecting: self.lastDir)
        }

        tap.shouldIntercept = { [weak self] point in
            guard let self, self.videoSpec, self.hud.isVisible else { return true }
            let local = CGPoint(x: point.x, y: (NSScreen.screens.first?.frame.maxY ?? 0) - point.y)
            return !self.hud.frame.contains(local)
        }
        tap.onMouseDown = { [weak self] in self?.select(.began, at: $0) }
        tap.onDrag = { [weak self] in self?.select(.moved, at: $0); return true }
        tap.onMouseUp = { [weak self] in self?.select(.ended, at: $0) }
        tap.onKey = { [weak self] code in
            guard let self, self.inspecting else { return false }
            switch Int(code) {
            case kVK_Escape:
                DispatchQueue.main.async { self.exitInspect(flash: false) }
                return true
            case kVK_UpArrow:
                self.selectParent()
                return true
            case kVK_DownArrow:
                self.selectChild()
                return true
            default:
                return false
            }
        }
    }

    @discardableResult
    private func registerHotKeys() -> [ShortcutAction: Bool] {
        var accepted: [ShortcutAction: Bool] = [:]
        for action in ShortcutAction.allCases {
            let shortcut = action.shortcut
            accepted[action] = HotKeys.register(id: action.id, keyCode: shortcut.keyCode, modifiers: shortcut.modifiers) { [weak self] in
                switch action {
                case .record: self?.toggleRecording()
                case .annotate: self?.toggleInspect()
                case .panel: self?.togglePanel()
                case .paste: self?.pasteLast()
                }
            }
        }
        return accepted
    }

    // MARK: Recording

    func application(_ application: NSApplication, open urls: [URL]) {
        if urls.contains(where: { $0.absoluteString == "bulles://settings" }) { settings.show(); return }
        guard urls.contains(where: { $0.absoluteString == "bulles://video-spec" }), !capture.isRecording, !processing, !starting else { return }
        let alert = NSAlert()
        alert.messageText = "Enregistrer une spécification vidéo ?"
        alert.informativeText = "Bulles enregistre l’écran sous le pointeur et le micro. Pendant la capture, cliquez sur Sélectionner, puis glissez pour entourer un composant ou son parent. Relâchez pour capturer."
        alert.addButton(withTitle: "Enregistrer")
        alert.addButton(withTitle: "Annuler")
        application.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn { startVideoSpec() }
    }

    @objc private func startVideoSpec() {
        guard !capture.isRecording, !processing, !starting else { return }
        videoSpec = true
        startRecording { [weak self] started in if !started { self?.videoSpec = false } }
    }

    @objc private func toggleRecording() {
        if capture.isRecording {
            stopRecording()
        } else {
            startRecording { _ in }
        }
    }

    private func startRecording(_ completion: @escaping (Bool) -> Void) {
        guard !starting, !processing, !capture.isRecording else { completion(false); return }
        // The Studio recorder also serves the global Record and Annotate shortcuts.
        if Bundle(url: Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent())?.bundleIdentifier == "app.bulles.Studio" {
            videoSpec = true
        }
        starting = true
        panelGeneration += 1
        hud.model.reset()
        hud.model.phase = .preparing
        hud.model.penAvailable = videoSpec
        hud.show()
        Task { @MainActor in
            defer { starting = false }
            do {
                guard await AVCaptureDevice.requestAccess(for: .audio) else {
                    throw NSError(domain: "Bulles", code: 1, userInfo: [NSLocalizedDescriptionKey: "Autorisez le microphone dans Réglages Système → Confidentialité et sécurité."])
                }
                if videoSpec && !CGPreflightScreenCaptureAccess() && !CGRequestScreenCaptureAccess() {
                    throw NSError(domain: "Bulles", code: 2, userInfo: [NSLocalizedDescriptionKey: "Autorisez l’enregistrement de l’écran dans Réglages Système → Confidentialité et sécurité, puis relancez Bulles Studio."])
                }
                let formatter = DateFormatter()
                formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss-SSS"
                let dir = sessionsRoot.appendingPathComponent(formatter.string(from: Date()))
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                if videoSpec {
                    let recorder = SpecMovie()
                    try await recorder.start(at: dir.appendingPathComponent("ecran.mov"))
                    movie = recorder
                }
                startLiveTranscription()
                try capture.start(to: dir.appendingPathComponent("audio.wav"))
                sessionDir = dir
                startedAt = Date()
                annotations = []
                pending = []
                lastError = nil
                hud.model.phase = .recording
                clock = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in self?.refreshStatus() }
                refreshStatus()
                hud.show()
                completion(true)
            } catch {
                stream?.cancel()
                stream = nil
                if let recorder = movie { try? await recorder.stop() }
                movie = nil
                lastError = error.localizedDescription
                hud.model.phase = .done
                hud.model.notice = "Enregistrement impossible"
                hud.model.warning = error.localizedDescription
                hud.show()
                completion(false)
            }
        }
    }

    /// Opens the live transcription and connects it to the microphone and to the panel.
    private func startLiveTranscription() {
        liveWords = []
        hud.model.recordShortcut = ShortcutAction.record.shortcut.display
        hud.model.annotateShortcut = ShortcutAction.annotate.shortcut.display
        hud.feed.clear()
        capture.onSpectrum = { [weak self] bands in self?.hud.feed.push(bands) }

        let language = UserDefaults.standard.string(forKey: "language") ?? "auto"
        let selection = SpeechSelection(language: language)
        recordingSpeech = selection
        guard let key = KeyStore.key(for: selection.provider) else {
            stream = nil
            capture.onChunk = nil
            hud.model.live = .offline
            hud.model.warning = Pipeline.MissingKey(provider: selection.provider).localizedDescription
            return
        }
        let stream = selection.stream(key: key)
        stream.onWords = { [weak self, weak stream] words in
            guard let self, self.stream === stream else { return }
            self.liveWords = words
            self.refreshLive()
        }
        stream.onState = { [weak self, weak stream] state in
            guard let self, self.stream === stream, self.capture.isRecording else { return }
            switch state {
            case .connecting: self.hud.model.live = .connecting
            case .live: self.hud.model.live = .live
            case .finished: break
            case .failed:
                self.hud.model.live = .offline
                self.hud.model.warning = "Direct interrompu : la transcription complète sera faite à l'arrêt."
            }
        }
        capture.onChunk = { [weak stream] chunk in stream?.send(chunk) }
        self.stream = stream
        stream.start()
    }

    /// Puts the words heard so far into their bubbles and shows the result in the panel.
    private func refreshLive() {
        let pieces = Segmenter.split(words: liveWords, clicksMs: annotations.map(\.timeMs))
        for (i, words) in pieces.bubbles.enumerated() where hud.model.bubbles.indices.contains(i) {
            let text = Segmenter.text(words)
            annotations[i].text = text
            if hud.model.bubbles[i].text != text { hud.model.bubbles[i].text = text }
        }
        hud.model.rest = Segmenter.text(pieces.rest)
        hud.model.revision += 1
    }

    private func stopRecording() {
        guard capture.isRecording, let dir = sessionDir else { return }
        exitInspect(flash: false)
        let duration = capture.stop()
        clock?.invalidate()
        processing = true
        hud.model.phase = .finishing
        refreshStatus()

        let started = startedAt
        let tasks = pending
        pending = []
        let stream = self.stream
        let selection = recordingSpeech
        Task { @MainActor in
            if let movie = self.movie {
                do { try await movie.stop() }
                catch { self.hud.model.warning = "Vidéo indisponible : \(error.localizedDescription)" }
            }
            self.movie = nil
            self.videoSpec = false
            for task in tasks { await task.value }
            var session = Session(startedAt: started, durationMs: duration, annotations: self.annotations)
            if let words = await stream?.finish(timeout: 8), (!words.isEmpty || stream is FileSpeechStream) {
                // The live transcript is complete: what was on screen is what gets exported.
                Pipeline.apply(words, to: &session)
            } else {
                do {
                    let transcript = try await Pipeline.transcribe(audio: dir.appendingPathComponent("audio.wav"), language: selection?.language ?? "auto", selection: selection)
                    Pipeline.apply(transcript.words, language: transcript.language, to: &session)
                } catch {
                    session.transcriptionError = error.localizedDescription
                    self.lastError = error.localizedDescription
                    self.hud.model.warning = error.localizedDescription
                }
            }
            self.stream = nil
            if UserDefaults.standard.bool(forKey: "jevEnabled"), session.annotations.contains(where: { !$0.text.isEmpty }) {
                do {
                    guard let key = KeyStore.jevKey else { throw Jev.Unavailable(detail: "ajoute la clé TypeSafe dans les réglages.") }
                    self.hud.model.notice = "Vérification des captures…"
                    session.annotations = try await Jev.review(session.annotations, in: dir, key: key)
                } catch {
                    self.hud.model.warning = "Vérification indisponible. " + error.localizedDescription
                    self.lastError = self.hud.model.warning
                }
            }
            self.annotations = session.annotations
            for annotation in session.annotations where self.hud.model.bubbles.indices.contains(annotation.index - 1) {
                self.hud.model.bubbles[annotation.index - 1].text = annotation.text
            }
            self.hud.model.rest = session.rest
            do {
                _ = try Pipeline.write(session, to: dir)
                DistributedNotificationCenter.default().postNotificationName(Notification.Name("app.bulles.Studio.refresh"), object: nil, userInfo: nil, deliverImmediately: true)
                let clip = Pipeline.clip(of: session, in: dir)
                self.lastDir = dir
                Pipeline.copy(clip, .text)
                self.followUp.arm(clip)
                self.hud.model.notice = "Texte copié"
                let images = clip.images.count
                let key = PasteFollowUp.isEnabled ? "⌘V" : ShortcutAction.paste.shortcut.display
                self.hud.model.hint = images == 0 ? nil : "\(key) colle le texte, puis \(images > 1 ? "les \(images) images" : "l'image")"
                NSSound(named: "Glass")?.play()
            } catch {
                self.lastError = error.localizedDescription
                self.hud.model.notice = "Session non enregistrée"
                self.hud.model.warning = error.localizedDescription
            }
            self.hud.model.phase = .done
            self.hud.model.revision += 1
            self.sessionDir = nil
            self.processing = false
            self.refreshStatus()
            SessionStore.cleanAudio()
            if self.sessions.isVisible { self.sessions.model.reload() }
            // A problem must be seen, even when the panel was hidden. Otherwise confirm the copy
            // for a moment, then leave the screen.
            if self.hud.model.warning != nil {
                self.hud.show()
            } else {
                let generation = self.panelGeneration
                // Longer when there is a hint to read.
                DispatchQueue.main.asyncAfter(deadline: .now() + (self.hud.model.hint == nil ? 1.2 : 3.5)) {
                    if self.panelGeneration == generation { self.hud.hide() }
                }
            }
        }
    }

    // MARK: Annotation mode

    @objc private func toggleInspect() {
        if inspecting {
            exitInspect(flash: false)
            return
        }
        if capture.isRecording && videoSpec { enterInspect(); return }
        guard AXIsProcessTrusted() else {
            lastError = "Accessibilité requise : autorise Bulles dans les réglages."
            settings.show()
            return
        }
        if capture.isRecording {
            enterInspect()
        } else {
            startRecording { started in
                if started { self.enterInspect() }
            }
        }
    }

    private func enterInspect() {
        guard !inspecting else { return }
        let useTap = AXIsProcessTrusted() && tap.start()
        if !videoSpec && !useTap {
            lastError = "Impossible d’intercepter le clic : vérifie l’autorisation Accessibilité."
            return
        }
        inspecting = true
        hud.model.inspecting = true
        chain = []
        currentFrame = nil
        currentLabel = nil
        if !useTap {
            overlay.show(onSelection: { [weak self] phase, point in self?.select(phase, at: point) },
                         onEscape: { [weak self] in self?.exitInspect(flash: false) })
        } else { overlay.show() }
        if videoSpec { hud.show() }
        let timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in self?.hoverTick() }
        RunLoop.main.add(timer, forMode: .common)
        hoverTimer = timer
    }

    private func select(_ phase: SelectionGesture, at point: CGPoint) {
        guard inspecting else { return }
        if phase == .began {
            hoverGeneration += 1
            let gesture = Drag(point)
            drag = gesture
            // Respect a parent previously selected with the keyboard.
            let start = chain.count > 1 && currentFrame?.contains(point) == true ? chain.last : nil
            let session = sessionDir
            axQueue.async {
                let levels = AX.selectionLevels(at: point, startingAt: start)
                DispatchQueue.main.async {
                    guard self.inspecting, self.sessionDir == session, self.drag === gesture || gesture.releasedAt != nil else { return }
                    gesture.levels = levels
                    self.updateDrag(gesture)
                }
            }
        } else if let drag, drag.releasedAt == nil {
            drag.point = point
            if phase == .ended { drag.releasedAt = capture.timeMs }
            updateDrag(drag)
        }
    }

    private func updateDrag(_ gesture: Drag) {
        guard let levels = gesture.levels else { return }
        let a = gesture.origin, b = gesture.point
        let element: AXUIElement?
        let frame: CGRect
        let label: String
        if !levels.isEmpty {
            let depth = AX.selectionDepth(from: a, to: b, count: levels.count)
            (element, frame, label) = levels[depth]
        } else {
            element = nil
            let width = max(12, abs(b.x - a.x)), height = max(12, abs(b.y - a.y))
            frame = CGRect(x: (a.x + b.x - width) / 2, y: (a.y + b.y - height) / 2, width: width, height: height)
            label = "Zone"
        }
        if drag === gesture {
            chain = element.map { [$0] } ?? []
            show(frame: frame, label: label)
        }
        if let time = gesture.releasedAt {
            annotate(at: a, time: time, element: element, frame: frame, label: label)
            guard drag === gesture else { return }
            drag = nil
            if videoSpec { chain = [] }
            else { DispatchQueue.main.async { self.exitInspect(flash: true) } }
        }
    }

    private func exitInspect(flash: Bool) {
        guard inspecting else { return }
        inspecting = false
        drag = nil
        hoverGeneration += 1
        hud.model.inspecting = false
        hoverTimer?.invalidate()
        hoverTimer = nil
        tap.stop()
        if flash {
            // Leave the numbered highlight on screen for a moment, as a confirmation.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                if !self.inspecting { self.overlay.hide() }
            }
        } else {
            overlay.hide()
        }
    }

    private func hoverTick() {
        guard inspecting, drag == nil, !hoverBusy else { return }
        let point = AX.cursor()
        // A parent chosen with the up arrow stays selected while the cursor is inside it.
        if chain.count > 1, let frame = currentFrame, frame.contains(point) { return }
        let generation = hoverGeneration
        hoverBusy = true
        axQueue.async {
            let element = AX.element(at: point)
            var frame = element.flatMap(AX.frame)
            var label = element.map { AX.label($0, frame: frame) }
            var blocked = false
            if frame == nil {
                // No element with a place on screen: mark the point itself, so that the click still makes a bubble
                // and the user sees that annotation mode is on.
                blocked = element.map(AX.windowsAreHidden) ?? false
                frame = CGRect(x: point.x - 22, y: point.y - 22, width: 44, height: 44)
                label = blocked ? "Point à l'écran · macOS ne donne pas les éléments" : "Point à l'écran"
            }
            DispatchQueue.main.async {
                self.hoverBusy = false
                guard self.inspecting, self.hoverGeneration == generation else { return }
                self.chain = element.map { [$0] } ?? []
                self.show(frame: frame, label: label)
                if blocked, self.hud.model.warning == nil {
                    let message = "macOS croit l'écran verrouillé et cache les éléments : seul le point est marqué. Verrouille puis déverrouille l'écran (⌃⌘Q)."
                    self.hud.model.warning = message
                    self.lastError = message
                }
            }
        }
    }

    private func selectParent() {
        guard let current = chain.last else { return }
        let currentFrame = self.currentFrame
        axQueue.async {
            // Skip ancestors that have no frame or the same frame: they would look like nothing happened.
            var node = AX.parent(current)
            var steps = 0
            while let candidate = node, steps < 8 {
                if AX.role(candidate) == "AXApplication" { return }
                if let frame = AX.frame(candidate), frame != currentFrame {
                    let label = AX.label(candidate, frame: frame)
                    DispatchQueue.main.async {
                        guard self.inspecting else { return }
                        self.chain.append(candidate)
                        self.show(frame: frame, label: label)
                    }
                    return
                }
                node = AX.parent(candidate)
                steps += 1
            }
        }
    }

    private func selectChild() {
        guard chain.count > 1 else { return }
        chain.removeLast()
        guard let element = chain.last else { return }
        axQueue.async {
            let frame = AX.frame(element)
            let label = AX.label(element, frame: frame)
            DispatchQueue.main.async {
                guard self.inspecting else { return }
                self.show(frame: frame, label: label)
            }
        }
    }

    private func show(frame: CGRect?, label: String?) {
        currentFrame = frame
        currentLabel = label
        overlay.update(frame: frame, label: label.map { $0 + "   " + Self.hint } ?? "")
    }

    /// Called on the click that ends annotation mode: creates the bubble.
    private func annotate(at cursor: CGPoint, time: Int, element: AXUIElement?, frame: CGRect, label: String) {
        guard capture.isRecording, let dir = sessionDir else { return }
        let index = annotations.count + 1
        let inBulles = element.map { AX.pid($0) == getpid() } ?? false
        let overlayWindows = overlay.windowIDs
        annotations.append(Annotation(index: index, timeMs: time))
        overlay.update(frame: frame, label: "", badge: index)
        hud.model.bubbles.append(HUDModel.Bubble(id: index, label: label))
        refreshLive()

        let fileName = String(format: "%02d.png", index)
        let storedZoom = UserDefaults.standard.double(forKey: "zoom")
        let zoom = CGFloat(storedZoom >= 1 ? storedZoom : 2)
        let queue = axQueue
        let task = Task { [weak self] in
            async let described: ElementInfo? = withCheckedContinuation { continuation in
                queue.async { continuation.resume(returning: element.map(AX.describe)) }
            }
            let screenshot: String?
            let failure: String?
            do {
                try await Capture.shot(cursor: cursor, element: frame, badge: index, zoom: zoom,
                                       hideOwnWindows: !inBulles, overlayWindows: overlayWindows,
                                       to: dir.appendingPathComponent(fileName))
                screenshot = fileName
                failure = nil
            } catch {
                screenshot = nil
                failure = "Capture d'écran impossible (\(error.localizedDescription)). Vérifie l'autorisation Enregistrement de l'écran."
            }
            let imageURL = dir.appendingPathComponent(fileName)
            let thumbnail = screenshot == nil ? nil : HUDModel.thumbnail(imageURL)
            let info = await described
            await MainActor.run { [weak self] in
                guard let self, self.annotations.indices.contains(index - 1) else { return }
                self.annotations[index - 1].element = info
                self.annotations[index - 1].screenshot = screenshot
                if let failure {
                    self.lastError = failure
                    self.hud.model.warning = failure
                }
                guard self.hud.model.bubbles.indices.contains(index - 1) else { return }
                self.hud.model.bubbles[index - 1].image = thumbnail
                self.hud.model.bubbles[index - 1].imageURL = imageURL
                self.hud.model.bubbles[index - 1].captureFailed = thumbnail == nil
                if info != nil { self.hud.model.bubbles[index - 1].label = MarkdownExporter.heading(info) }
                self.hud.model.revision += 1
            }
        }
        pending.append(task)
    }

    // MARK: Menu

    private func refreshStatus() {
        guard let button = statusItem.button else { return }
        // Always the logo; it turns red while recording.
        if button.image !== Self.menuBarLogo { button.image = Self.menuBarLogo }
        if capture.isRecording {
            let seconds = capture.timeMs / 1000
            if hud.model.seconds != seconds { hud.model.seconds = seconds }
            hud.model.blink.toggle()
            button.contentTintColor = .systemRed
            button.title = String(format: " %d:%02d · %d", seconds / 60, seconds % 60, annotations.count)
        } else if processing {
            button.contentTintColor = nil
            button.title = " Transcription…"
        } else {
            button.contentTintColor = nil
            button.title = ""
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func add(_ title: String, _ action: Selector?, enabled: Bool = true) {
            let item = NSMenuItem(title: title, action: enabled ? action : nil, keyEquivalent: "")
            item.target = self
            item.isEnabled = enabled && action != nil
            menu.addItem(item)
        }
        menu.autoenablesItems = false

        if processing {
            add("Transcription en cours…", nil)
        } else if capture.isRecording {
            add("Arrêter et transcrire    " + ShortcutAction.record.shortcut.display, #selector(toggleRecording))
        } else {
            add("Démarrer l'enregistrement    " + ShortcutAction.record.shortcut.display, #selector(toggleRecording))
        }
        add("Annoter un élément    " + ShortcutAction.annotate.shortcut.display, #selector(toggleInspect), enabled: !processing)
        menu.addItem(.separator())
        if capture.isRecording || processing {
            add((hud.isVisible ? "Masquer le panneau    " : "Afficher le panneau    ") + ShortcutAction.panel.shortcut.display,
                #selector(togglePanel))
            menu.addItem(.separator())
        }
        if !capture.isRecording && !processing { add("Nouvelle spécification vidéo…", #selector(startVideoSpec)) }
        add("Enregistrements…", #selector(showSessions))
        add("Coller le dernier : texte puis images    " + ShortcutAction.paste.shortcut.display, #selector(pasteLast))
        add("Copier le dernier prompt", #selector(copyLastText))
        add("Copier les images du dernier", #selector(copyLastImages))
        if let lastError {
            menu.addItem(.separator())
            add("⚠︎ " + String(lastError.prefix(110)), nil)
        }
        menu.addItem(.separator())
        settings.model.refresh()
        add((settings.model.allGranted ? "" : "⚠︎ Autorisations manquantes — ") + "Réglages…", #selector(openSettingsWindow))
        add(mark(KeyStore.key(for: SpeechSelection.provider) != nil) + " Clé " + SpeechSelection.provider.name + "…", #selector(askForKey))
        menu.addItem(.separator())
        add("Quitter Bulles", #selector(quit))
    }

    private func mark(_ ok: Bool) -> String { ok ? "✓" : "✗" }

    /// The session copied last, or after a restart the most recent one on disk.
    private func latestClip() -> Pipeline.Clip? {
        Pipeline.lastClip ?? SessionStore.recent(in: sessionsRoot, limit: 1).first.map { Pipeline.clip(of: $0.session, in: $0.folder) }
    }

    /// Pastes the text then the images into the app in front.
    @objc private func pasteLast() {
        guard let clip = latestClip() else { return }
        guard AXIsProcessTrusted() else {
            lastError = "Accessibilité requise pour coller : autorise Bulles dans les réglages."
            settings.show()
            return
        }
        Paster.paste(clip)
    }

    @objc private func copyLastText() {
        guard let clip = latestClip() else { return }
        Pipeline.copy(clip, .text)
        followUp.arm(clip)
    }

    @objc private func copyLastImages() {
        if let clip = latestClip(), !clip.images.isEmpty { Pipeline.copy(clip, .images) }
    }

    /// Hides the recording panel, or brings it back. The recording goes on either way.
    @objc private func togglePanel() {
        guard capture.isRecording || processing else { return }
        if hud.isVisible { hud.hide() } else { hud.show() }
    }

    @objc private func showSessions() {
        sessions.show()
    }

    @objc private func openSettingsWindow() { settings.show() }

    @objc private func askForKey() {
        let alert = NSAlert()
        let provider = SpeechSelection.provider
        alert.messageText = "Clé API " + provider.name
        alert.informativeText = "Elle est conservée dans le trousseau de macOS."
        let field = NSSecureTextField(frame: CGRect(x: 0, y: 0, width: 320, height: 24))
        alert.accessoryView = field
        alert.addButton(withTitle: "Enregistrer")
        alert.addButton(withTitle: "Annuler")
        alert.window.initialFirstResponder = field
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn, !field.stringValue.isEmpty {
            if !KeyStore.save(field.stringValue, for: provider) { lastError = "La clé n'a pas pu être enregistrée dans le trousseau." }
        }
    }

    @objc private func quit() {
        if capture.isRecording { _ = capture.stop() }
        NSApp.terminate(nil)
    }
}
