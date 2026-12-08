@preconcurrency import AppKit
import AVFoundation
import RocMetal
import BullesCore
import Carbon.HIToolbox

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private var confirmation: NSWindow?
    private var movie: SpecMovie?
    private var quitting = false
    private var starting = false
    private var queuedToggles = 0
    private var closingMovie: Task<String?, Never>?
    private var videoSpec = false
    private final class Drag {
        let origin: CGPoint
        var point: CGPoint
        var releasedAt: Int?
        var levels: [(element: AXUIElement, frame: CGRect, label: String, contour: ComponentContour)]?
        init(_ point: CGPoint) { origin = point; self.point = point }
    }
    private var drag: Drag?
    private let capture = AudioCapture()
    private let hud = HUDController()
    private let watchdog = Watchdog()
    private let overlay = OverlayController()
    private let settings = SettingsWindowController()
    private let followUp = PasteFollowUp()
    private let axQueue = DispatchQueue(label: "app.bulles.ax")
    private let sessionsRoot = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Bulles")

    // Current session.
    private var sessionLock: SessionFolderLock?
    private var sessionDir: URL?
    private var startedAt = Date()
    // Pending screenshots and the exporter retain their own recording after the next start.
    private final class CaptureNotes { var items: [Annotation] = [] }
    private var notes = CaptureNotes()
    private var pending: [Task<Void, Never>] = []
    private var recentFolders: Set<String> = []
    private var finishingCount = 0
    private var processing: Bool { finishingCount > 0 }
    private var lastStudioState: String?
    private var clock: Timer?
    /// Live transcription of the current session, and the words it has heard so far.
    private var stream: LiveSpeech?
    private var recordingSpeech: SpeechSelection?
    private var liveWords: [Word] = []

    // Annotation mode.
    private var inspecting = false

    /// Changes each time the panel gets new content, so that a delayed "hide" only closes what it was meant for.
    private var panelGeneration = 0
    private var lastDir: URL?
    private var lastError: String?

    private static let menuBarLogo: NSImage = {
        let image = Mascot.menuBarImage()
        image.accessibilityDescription = "Bulles"
        return image
    }()

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let url = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
           let icon = NSImage(contentsOf: url) {
            NSApp.applicationIconImage = icon
        }
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        refreshStatus()
        SessionStore.scheduleCleanup()
        Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { _ in SessionStore.scheduleCleanup() }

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

        hud.model.onStop = { [weak self] in self?.stopRecording() }
        hud.model.onAnnotate = { [weak self] in self?.toggleInspect() }
        hud.model.onHide = { [weak self] in self?.hud.hide() }
        hud.model.onShowSessions = { [weak self] in
            guard let self else { return }
            self.hud.hide()
            StudioWindow.show()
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
                case .purgeMedia: self?.purgeMedia()
                }
            }
        }
        return accepted
    }

    // MARK: Recording

    func application(_ application: NSApplication, open urls: [URL]) {
        if urls.contains(where: { $0.absoluteString == "bulles://settings" }) { settings.show(); return }
        guard urls.contains(where: { $0.absoluteString == "bulles://video-spec" }), !capture.isRecording, !starting else { return }
        if let confirmation, confirmation.isVisible { confirmation.makeKeyAndOrderFront(nil); return }
        guard let resources = Bundle.main.resourceURL,
              let view = try? RocSurface(resources: resources, engineName: "panel", onAction: { [weak self] action in
                  guard let self, self.confirmation?.isVisible == true else { return }
                  self.confirmation?.close()
                  self.confirmation = nil
                  if action == "start" { self.startVideoSpec() }
              }) else { return }
        let window = BullesWindow(contentRect: CGRect(x: 0,y: 0,width: 620,height: 234), styleMask: [.titled,.closable], backing: .buffered, defer: false)
        window.title = "Bulles"
        window.isReleasedWhenClosed = false
        window.contentView = view
        window.center()
        confirmation = window
        application.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        view.update(["confirm"])

    }

    @objc func startVideoSpec() {
        guard !capture.isRecording, !starting else { return }
        videoSpec = true
        startRecording { [weak self] started in if !started { self?.videoSpec = false } }
    }

    @objc private func toggleRecording() {
        if starting {
            queuedToggles += 1
            return
        }
        if capture.isRecording {
            stopRecording()
        } else {
            startRecording { _ in }
        }
    }

    private func startRecording(_ completion: @escaping (Bool) -> Void) {
        guard !quitting, !starting, !capture.isRecording else { completion(false); return }
        // The Studio recorder also serves the global Record and Annotate shortcuts.
        if Bundle.main.bundleIdentifier == "app.bulles.Studio" {
            videoSpec = true
        }
        settings.protectCredentials(true)
        starting = true
        panelGeneration += 1
        hud.model.reset()
        hud.model.phase = .preparing
        hud.model.penAvailable = videoSpec
        hud.show()
        Task { @MainActor in
            defer {
                starting = false
                while queuedToggles > 0 && !starting && !quitting {
                    queuedToggles -= 1
                    toggleRecording()
                }
                if quitting {
                    stopRecording()
                    finishQuitIfReady()
                }
            }
            do {
                try await RecordingPermission.authorizeMicrophone()
                let formatter = DateFormatter()
                formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss-SSS"
                var timestamp = Date()
                let fm = FileManager.default
                try fm.createDirectory(at: sessionsRoot, withIntermediateDirectories: true)
                var dir = sessionsRoot.appendingPathComponent(formatter.string(from: timestamp))
                while true {
                    do {
                        try fm.createDirectory(at: dir, withIntermediateDirectories: false)
                        break
                    } catch CocoaError.fileWriteFileExists {
                        timestamp.addTimeInterval(0.001)
                        dir = sessionsRoot.appendingPathComponent(formatter.string(from: timestamp))
                    }
                }
                guard let lock = SessionFolderLock(dir) else { throw CocoaError(.fileWriteUnknown) }
                sessionLock = lock
                if videoSpec {
                    _ = await closingMovie?.value
                    closingMovie = nil
                    let recorder = SpecMovie()
                    try await recorder.start(at: dir.appendingPathComponent("ecran.mov"))
                    movie = recorder
                }
                startLiveTranscription()
                movie?.markMicrophoneStart()
                try capture.start(to: dir.appendingPathComponent("audio.wav"))
                sessionDir = dir
                startedAt = Date()
                notes = CaptureNotes()
                pending = []
                lastError = nil
                hud.model.phase = .recording
                clock = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in self?.refreshStatus() }
                refreshStatus()
                hud.show()
                completion(true)
            } catch {
                queuedToggles = 0
                stream?.cancel()
                stream = nil
                if let recorder = movie { try? await recorder.stop() }
                movie = nil
                _ = await closingMovie?.value
                sessionLock = nil
                settings.protectCredentials(false)
                let failure = SpecMovie.permissionError(error) ?? error
                lastError = failure.localizedDescription
                hud.model.phase = .done
                hud.model.permission = failure as? RecordingPermission
                hud.model.notice = InterfaceLanguage.text("Enregistrement impossible")
                hud.model.warning = failure.localizedDescription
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
        let generation = panelGeneration
        capture.onSpectrum = { [weak self] bands in
            guard let self, self.panelGeneration == generation, self.capture.isRecording else { return }
            self.hud.feed.push(bands)
        }

        let language = UserDefaults.recorder.string(forKey: "language") ?? "auto"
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
            guard let self, let stream, self.stream === stream else { return }
            self.liveWords = words
            self.refreshLive()
        }
        stream.onState = { [weak self, weak stream] state in
            guard let self, let stream, self.stream === stream, self.capture.isRecording else { return }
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
        let pieces = Segmenter.split(words: liveWords, clicksMs: notes.items.map(\.timeMs))
        for (i, words) in pieces.bubbles.enumerated() where hud.model.bubbles.indices.contains(i) {
            let text = Segmenter.text(words)
            notes.items[i].text = text
            if hud.model.bubbles[i].text != text { hud.model.bubbles[i].text = text }
        }
        hud.model.rest = Segmenter.text(pieces.rest)
        hud.model.revision += 1
    }

    func stopRecording() {
        guard capture.isRecording, let dir = sessionDir else { return }
        exitInspect()
        let duration = capture.stop()
        clock?.invalidate()
        finishingCount += 1
        hud.model.phase = .finishing
        refreshStatus()

        let generation = panelGeneration
        let started = startedAt
        let tasks = pending
        let capturedNotes = notes
        let stream = self.stream
        let selection = recordingSpeech
        let recorder = movie
        pending = []
        self.stream = nil
        movie = nil
        let lock = sessionLock
        sessionLock = nil
        sessionDir = nil
        videoSpec = false
        let previousClose = closingMovie
        let close = Task { @MainActor () -> String? in
            _ = await previousClose?.value
            do { try await recorder?.stop(); return nil }
            catch { return "Vidéo indisponible : " + error.localizedDescription }
        }
        closingMovie = close
        Task { @MainActor in
            defer {
                withExtendedLifetime(lock) {}
                self.finishingCount -= 1
                self.refreshStatus()
                self.finishQuitIfReady()
            }
            let finalWords = Task { await stream?.finish(timeout: 8) }
            let videoWarning = await close.value
            if generation == self.panelGeneration {
                self.settings.protectCredentials(false)
                if let videoWarning { self.hud.model.warning = videoWarning }
            }
            for task in tasks { await task.value }
            var session = Session(startedAt: started, durationMs: duration, annotations: capturedNotes.items)
            if let words = await finalWords.value, (!words.isEmpty || stream is FileSpeechStream) {
                // The live transcript is complete: what was on screen is what gets exported.
                Pipeline.apply(words, to: &session)
            } else {
                do {
                    let transcript = try await Pipeline.transcribe(audio: dir.appendingPathComponent("audio.wav"), language: selection?.language ?? "auto", selection: selection)
                    Pipeline.apply(transcript.words, language: transcript.language, to: &session)
                } catch {
                    session.transcriptionError = error.localizedDescription
                    if generation == self.panelGeneration {
                        self.lastError = error.localizedDescription
                        self.hud.model.warning = error.localizedDescription
                    }
                }
            }
            do {
                let finished = session
                let clip = try await Task.detached(priority: .utility) {
                    try Pipeline.persist(finished, to: dir)
                    return Pipeline.clip(of: finished, in: dir)
                }.value
                self.notifyStudio(of: dir.lastPathComponent)
                SessionStore.scheduleCleanup()
                guard self.panelGeneration == generation else { return }
                for annotation in session.annotations where self.hud.model.bubbles.indices.contains(annotation.index - 1) {
                    self.hud.model.bubbles[annotation.index - 1].text = annotation.text
                }
                self.hud.model.rest = session.rest
                self.lastDir = dir
                Pipeline.copy(clip, .text)
                self.followUp.arm(clip)
                self.hud.model.notice = clip.text.isEmpty ? (clip.images.isEmpty ? InterfaceLanguage.text("Aucune remarque enregistrée.") : InterfaceLanguage.text("Captures copiées")) : InterfaceLanguage.text("Texte copié")
                let images = clip.images.count
                let key = PasteFollowUp.isEnabled ? "⌘V" : ShortcutAction.paste.shortcut.display
                self.hud.model.hint = images == 0 || clip.text.isEmpty ? nil : "\(key) colle le texte, puis \(images > 1 ? "les \(images) images" : "l'image")"
                NSSound(named: "Glass")?.play()
            } catch {
                guard self.panelGeneration == generation else {
                    NSLog("Bulles: session write failed for %@: %@", dir.lastPathComponent,error.localizedDescription)
                    return
                }
                self.lastError = error.localizedDescription
                self.hud.model.notice = InterfaceLanguage.text("Session non enregistrée")
                self.hud.model.warning = error.localizedDescription
            }
            self.hud.model.phase = .done
            self.hud.model.revision += 1


            // A problem must be seen, even when the panel was hidden. Otherwise confirm the copy
            // for a moment, then leave the screen.
            if self.hud.model.warning != nil {
                self.hud.show()
            } else {
                let generation = self.panelGeneration
                // Copy is complete. Return the screen promptly.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.65) {
                    if self.panelGeneration == generation { self.hud.hide() }
                }
            }
        }
    }

    func cleanHistory() {
        let folders = SessionStore.historyFolders()
        guard !folders.isEmpty else { return }
        let alert = NSAlert()
        alert.messageText = InterfaceLanguage.text("Nettoyer les sessions ?")
        alert.informativeText = InterfaceLanguage.text("Les sessions seront déplacées à la corbeille avec leurs médias et leur texte. La capture en cours est conservée.")
        alert.addButton(withTitle: InterfaceLanguage.text("Annuler"))
        alert.addButton(withTitle: InterfaceLanguage.text("Mettre à la corbeille"))
        alert.addButton(withTitle: InterfaceLanguage.text("Selon mes réglages"))
        let choice = alert.runModal()
        guard choice == .alertSecondButtonReturn || choice == .alertThirdButtonReturn else { return }
        let retention: AudioRetention = choice == .alertThirdButtonReturn ? SessionStore.sessionRetention : .none
        SessionStore.maintenance.async {
            do { try SessionStore.trashSessions(folders, olderThan: retention) }
            catch { DispatchQueue.main.async { NSApp.presentError(error) } }
        }
    }

    private func notifyStudio(of folder: String) {
        let scheduled = !recentFolders.isEmpty
        recentFolders.insert(folder)
        guard !scheduled else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
            let folders = self.recentFolders.sorted().joined(separator: ",")
            self.recentFolders.removeAll(keepingCapacity: true)
            DistributedNotificationCenter.default().postNotificationName(Notification.Name("app.bulles.Studio.refresh"), object: folders, userInfo: nil, deliverImmediately: true)
        }
    }

    // MARK: Annotation mode

    @objc private func toggleInspect() {
        if inspecting {
            exitInspect()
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
        inspecting = true
        hud.model.inspecting = true
        overlay.show(onStroke: { [weak self] points in
            guard let self, let first = points.first else { return }
            self.annotate(at: first, time: self.capture.timeMs, element: nil, frame: nil,
                          label: InterfaceLanguage.text("Tracé"), stroke: points)
        }, onSelection: { [weak self] phase, point in self?.select(phase, at: point) },
           onEscape: { [weak self] in self?.exitInspect() })
        if videoSpec { hud.show() }
    }

    private func select(_ phase: SelectionGesture, at point: CGPoint) {
        guard inspecting else { return }
        if phase == .began {
            guard AXIsProcessTrusted() else {
                hud.model.warning = "Autorise l’accessibilité dans les réglages macOS pour sélectionner un composant."
                return
            }
            let gesture = Drag(point)
            drag = gesture
            let windows = overlay.windowIDs
            let session = sessionDir
            axQueue.async {
                let levels = AX.selectionLevels(at: point, excluding: windows)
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
        guard !levels.isEmpty else {
            if gesture.releasedAt != nil { drag = nil }
            hud.model.hint = InterfaceLanguage.text("Aucun composant accessible à cet endroit.")
            return
        }
        let depth = AX.selectionDepth(from: a, to: b, count: levels.count)
        let target = levels[depth]
        if drag === gesture {
            overlay.update(frame: target.frame, label: target.label, contour: target.contour)
        }
        if let time = gesture.releasedAt {
            annotate(at: a, time: time, element: target.element, frame: target.frame,
                     label: target.label, contour: target.contour)
            if drag === gesture { drag = nil }
        }
    }

    private func exitInspect() {
        guard inspecting else { return }
        inspecting = false
        drag = nil
        hud.model.inspecting = false
        overlay.hide()
    }

    private func annotate(at cursor: CGPoint, time: Int, element: AXUIElement?, frame: CGRect?, label: String,
                          stroke: [CGPoint] = [], contour: ComponentContour = ComponentContour()) {
        guard capture.isRecording, let dir = sessionDir else { return }
        let capturedNotes = notes
        let index = capturedNotes.items.count + 1
        let inBulles = element.map { AX.pid($0) == getpid() } ?? false
        let overlayWindows = overlay.windowIDs
        capturedNotes.items.append(Annotation(index: index, timeMs: time))
        let recording = movie
        let videoFrame = recording?.snapshot()
        overlay.update(frame: frame, label: "", badge: index, contour: contour)
        hud.model.bubbles.append(HUDModel.Bubble(id: index, label: label))
        refreshLive()

        let fileName = String(format: "%02d.png", index)
        let storedZoom = UserDefaults.recorder.double(forKey: "zoom")
        let zoom = CGFloat(storedZoom >= 1 ? storedZoom : 2)
        let queue = axQueue
        let task = Task { [weak self] in
            async let described: ElementInfo? = withCheckedContinuation { continuation in
                queue.async { continuation.resume(returning: element.map(AX.describe)) }
            }
            let screenshot: String?
            let failure: String?
            do {
                if recording != nil && videoFrame == nil { throw Capture.Failure.frameUnavailable }
                try await Capture.shot(cursor: cursor, element: frame, badge: index, zoom: zoom,
                                       frame: videoFrame, hideOwnWindows: !inBulles, overlayWindows: overlayWindows, stroke: stroke, contour: contour,
                                       to: dir.appendingPathComponent(fileName))
                screenshot = fileName
                failure = nil
            } catch {
                screenshot = nil
                failure = "Capture d'écran impossible (\(error.localizedDescription))."
            }
            let imageURL = dir.appendingPathComponent(fileName)
            let thumbnail = screenshot == nil ? nil : HUDModel.thumbnail(imageURL)
            let info = await described
            await MainActor.run { [weak self] in
                capturedNotes.items[index - 1].element = info
                capturedNotes.items[index - 1].screenshot = screenshot
                guard let self, self.notes === capturedNotes, !self.starting else { return }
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
        let elapsed = capture.timeMs / 1000
        let state = capture.isRecording ? String(format: "%d:%02d", elapsed / 60, elapsed % 60) : "idle"
        if lastStudioState != state {
            lastStudioState = state
            NotificationCenter.default.post(name: Notification.Name("app.bulles.Studio.state"), object: state)
        }
        guard let button = statusItem.button else { return }
        // Always the logo; it turns red while recording.
        if button.image !== Self.menuBarLogo { button.image = Self.menuBarLogo }
        if capture.isRecording {
            let seconds = capture.timeMs / 1000
            if hud.model.seconds != seconds { hud.model.seconds = seconds }
            hud.model.blink.toggle()
            button.contentTintColor = .systemRed
            button.title = String(format: " %d:%02d · %d", seconds / 60, seconds % 60, notes.items.count)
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
            if action == #selector(openSettingsWindow) { item.keyEquivalent = ","; item.keyEquivalentModifierMask = .command }
            item.target = self
            item.isEnabled = enabled && action != nil
            menu.addItem(item)
        }
        menu.autoenablesItems = false

        if processing {
            add(InterfaceLanguage.text("Transcription en cours…"), nil)
        }
        if capture.isRecording {
            add(InterfaceLanguage.text("Arrêter et transcrire    ") + ShortcutAction.record.shortcut.display, #selector(toggleRecording))
        } else {
            add(InterfaceLanguage.text("Démarrer l'enregistrement    ") + ShortcutAction.record.shortcut.display, #selector(toggleRecording))
        }
        add(InterfaceLanguage.text("Annoter un élément    ") + ShortcutAction.annotate.shortcut.display, #selector(toggleInspect), enabled: !starting)
        menu.addItem(.separator())
        if capture.isRecording || processing {
            add((hud.isVisible ? InterfaceLanguage.text("Masquer le panneau    ") : InterfaceLanguage.text("Afficher le panneau    ")) + ShortcutAction.panel.shortcut.display,
                #selector(togglePanel))
            menu.addItem(.separator())
        }
        if !capture.isRecording && !starting { add(InterfaceLanguage.text("Nouvelle spécification vidéo…"), #selector(startVideoSpec)) }
        add(InterfaceLanguage.text("Enregistrements…"), #selector(showSessions))
        add(InterfaceLanguage.text("Coller le dernier : texte puis images    ") + ShortcutAction.paste.shortcut.display, #selector(pasteLast))
        add(InterfaceLanguage.text("Copier le dernier prompt"), #selector(copyLastText))
        add(InterfaceLanguage.text("Copier les images du dernier"), #selector(copyLastImages))
        if let lastError {
            menu.addItem(.separator())
            add("⚠︎ " + String(lastError.prefix(110)), nil)
        }
        menu.addItem(.separator())
        settings.model.refresh()
        add((settings.model.allGranted ? "" : "⚠︎ Autorisations manquantes — ") + InterfaceLanguage.text("Réglages…"), #selector(openSettingsWindow))
        add(mark(KeyStore.key(for: SpeechSelection.provider, allowPrompt: false) != nil) + InterfaceLanguage.text(" Clé ") + SpeechSelection.provider.name + "…", #selector(askForKey))
        menu.addItem(.separator())
        add(ShortcutAction.purgeMedia.title + "    " + ShortcutAction.purgeMedia.shortcut.display, #selector(purgeMedia))
        add(InterfaceLanguage.text("Quitter Bulles"), #selector(quit))
    }

    @objc private func purgeMedia() {
        SessionStore.maintenance.async {
            SessionStore.purgeMedia()
            DispatchQueue.main.async { [weak self] in
                self?.followUp.disarm()
                DistributedNotificationCenter.default().postNotificationName(Notification.Name("app.bulles.Studio.refresh"), object: nil, userInfo: nil, deliverImmediately: true)
            }
        }
    }

    private func mark(_ ok: Bool) -> String { ok ? "✓" : "✗" }

    /// The session copied last, or after a restart the most recent one on disk.
    private func latestClip() -> Pipeline.Clip? {
        if let previous = Pipeline.lastClip, let folder = previous.folder, let session = SessionStore.load(folder) {
            return Pipeline.clip(of: session, in: folder)
        }
        return SessionStore.recent(in: sessionsRoot, limit: 1).first.map { Pipeline.clip(of: $0.session, in: $0.folder) }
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

    func copySession(named name: String) {
        let root = ProcessInfo.processInfo.environment["BULLES_SESSIONS"].map { URL(fileURLWithPath: $0) } ?? sessionsRoot
        let folder = root.appendingPathComponent(name).resolvingSymlinksInPath()
        guard folder.deletingLastPathComponent().path == root.resolvingSymlinksInPath().path,
              let session = SessionStore.load(folder) else { NSSound.beep(); return }
        let clip = Pipeline.clip(of: session, in: folder)
        followUp.disarm()
        if !clip.text.isEmpty, !clip.images.isEmpty, PasteFollowUp.isEnabled, AXIsProcessTrusted() {
            Pipeline.copy(clip, .text)
            if followUp.arm(clip) { return }
        }
        if !Pipeline.copySession(clip) { NSSound.beep() }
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
        StudioWindow.show()
    }

    @objc private func openSettingsWindow() { settings.show() }

    @objc private func askForKey() { settings.show() }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard starting || capture.isRecording || processing else { return .terminateNow }
        quitting = true
        queuedToggles = 0
        stopRecording()
        return .terminateLater
    }

    private func finishQuitIfReady() {
        if quitting && !starting && !processing && !capture.isRecording {
            NSApp.reply(toApplicationShouldTerminate: true)
        }
    }

    @objc private func quit() { NSApp.terminate(nil) }
}
