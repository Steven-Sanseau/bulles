@preconcurrency import AppKit
import AVFoundation
import BullesCore
import Carbon.HIToolbox
import Combine
import RocMetal

// MARK: Shortcuts

struct Shortcut: Codable, Equatable {
    var keyCode: Int
    /// Carbon modifier mask (cmdKey, optionKey, controlKey, shiftKey).
    var modifiers: Int
    /// Text shown to the user, such as "⌃⌥R".
    var display: String
}

enum ShortcutAction: String, CaseIterable {
    case record
    case annotate
    case panel
    case paste
    case purgeMedia

    var id: UInt32 {
        switch self {
        case .record: return 1
        case .annotate: return 2
        case .panel: return 3
        case .purgeMedia: return 5
        case .paste: return 4
        }
    }

    var title: String {
        switch self {
        case .record: return InterfaceLanguage.text("Démarrer / arrêter l'enregistrement")
        case .annotate: return InterfaceLanguage.text("Annoter un élément")
        case .panel: return InterfaceLanguage.text("Masquer / afficher le panneau")
        case .purgeMedia: return InterfaceLanguage.text("Mettre tous les audios et captures à la corbeille")
        case .paste: return InterfaceLanguage.text("Coller le dernier : texte puis images")
        }
    }

    var fallback: Shortcut {
        switch self {
        case .record: return Shortcut(keyCode: kVK_ANSI_R, modifiers: controlKey | optionKey, display: "⌃⌥R")
        case .annotate: return Shortcut(keyCode: kVK_ANSI_B, modifiers: controlKey | optionKey, display: "⌃⌥B")
        case .panel: return Shortcut(keyCode: kVK_ANSI_H, modifiers: controlKey | optionKey, display: "⌃⌥H")
        case .purgeMedia: return Shortcut(keyCode: kVK_Delete, modifiers: controlKey | optionKey | shiftKey, display: "⌃⌥⇧⌫")
        case .paste: return Shortcut(keyCode: kVK_ANSI_V, modifiers: controlKey | optionKey, display: "⌃⌥V")
        }
    }

    private var defaultsKey: String { "shortcut." + rawValue }

    var shortcut: Shortcut {
        guard let data = UserDefaults.standard.data(forKey: defaultsKey),
              let saved = try? JSONDecoder().decode(Shortcut.self, from: data) else { return fallback }
        return saved
    }

    func save(_ shortcut: Shortcut?) {
        if let shortcut, let data = try? JSONEncoder().encode(shortcut) {
            UserDefaults.standard.set(data, forKey: defaultsKey)
        } else {
            UserDefaults.standard.removeObject(forKey: defaultsKey)
        }
    }
}

extension Shortcut {
    private static let namedKeys: [Int: String] = [
        kVK_Space: "Espace", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫", kVK_Escape: "⎋",
        kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_DownArrow: "↓", kVK_UpArrow: "↑",
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
        kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
    ]

    /// Builds a shortcut from a key press, or nil when the combination cannot be a global shortcut.
    init?(event: NSEvent) {
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        let code = Int(event.keyCode)
        let isFunctionKey = Self.namedKeys[code]?.hasPrefix("F") == true
        // A plain letter, or a letter with only Shift, would make typing impossible.
        guard isFunctionKey || !flags.intersection([.command, .control, .option]).isEmpty else { return nil }

        var mask = 0
        var symbols = ""
        if flags.contains(.control) { mask |= controlKey; symbols += "⌃" }
        if flags.contains(.option) { mask |= optionKey; symbols += "⌥" }
        if flags.contains(.shift) { mask |= shiftKey; symbols += "⇧" }
        if flags.contains(.command) { mask |= cmdKey; symbols += "⌘" }
        let key = Self.namedKeys[code] ?? event.charactersIgnoringModifiers?.uppercased() ?? "?"
        self.init(keyCode: code, modifiers: mask, display: symbols + key)
    }
}

// MARK: Model

enum RecordingPermission: String, LocalizedError {
    case microphone = "Privacy_Microphone"
    case screen = "Privacy_ScreenCapture"
    case restrictedMicrophone = "RestrictedMicrophone"

    var settingsPane: String { self == .restrictedMicrophone ? Self.microphone.rawValue : rawValue }

    static func authorizeMicrophone() async throws {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return
        case .notDetermined:
            if await AVCaptureDevice.requestAccess(for: .audio) { return }
            throw RecordingPermission.microphone
        case .restricted: throw RecordingPermission.restrictedMicrophone
        default: throw RecordingPermission.microphone
        }
    }

    var errorDescription: String? {
        if self == .restrictedMicrophone { return InterfaceLanguage.text("L’accès au micro est limité par une règle de macOS.") }
        return InterfaceLanguage.text(self == .microphone
            ? "Autorisez le microphone dans Réglages Système."
            : "Autorisez l’enregistrement de l’écran dans Réglages Système, puis relancez Bulles Studio.")
    }
}

final class SettingsModel: ObservableObject {
    @Published var accessibility = false
    @Published var screen = false
    @Published var microphone = false
    @Published var shortcuts: [ShortcutAction: Shortcut] = [:]
    @Published var recordingAction: ShortcutAction?
    @Published var message: String?

    /// Registers the saved shortcuts again and tells which ones macOS accepted.
    var applyShortcuts: (() -> [ShortcutAction: Bool])?

    private var monitor: Any?
    private var timer: Timer?

    var allGranted: Bool { accessibility && screen && microphone }

    init() {
        for action in ShortcutAction.allCases { shortcuts[action] = action.shortcut }
        refresh()
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.refresh() }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func refresh() {
        let state = (AXIsProcessTrusted(), CGPreflightScreenCaptureAccess(),
                     AVCaptureDevice.authorizationStatus(for: .audio) == .authorized)
        guard state != (accessibility, screen, microphone) || timer == nil else { return }
        (accessibility, screen, microphone) = state
        let line = "permissions accessibility=\(state.0) screen=\(state.1) microphone=\(state.2)\n"
        FileHandle.standardError.write(line.data(using: .utf8)!)
    }

    // Each request makes macOS add Bulles to the matching list in System Settings;
    // an app that never asked is simply absent from the list.

    func requestAccessibility() {
        let prompt = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        if !AXIsProcessTrustedWithOptions(prompt) { Self.openPane("Privacy_Accessibility") }
    }

    func requestScreen() {
        if !CGRequestScreenCaptureAccess() { Self.openPane("Privacy_ScreenCapture") }
    }

    func requestMicrophone() {
        if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
            AVCaptureDevice.requestAccess(for: .audio) { _ in
                DispatchQueue.main.async { self.refresh() }
            }
        } else {
            Self.openPane("Privacy_Microphone")
        }
    }

    static func openPane(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") {
            NSWorkspace.shared.open(url)
        }
    }

    func relaunch() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "sleep 0.7; /usr/bin/open \"$0\"", Bundle.main.bundlePath]
        try? process.run()
        NSApp.terminate(nil)
    }

    // MARK: Shortcut recording

    func toggleRecording(_ action: ShortcutAction) {
        if recordingAction == action {
            endRecording()
            return
        }
        endRecording()
        recordingAction = action
        message = nil
        // The current shortcuts are switched off meanwhile, otherwise pressing one would trigger it.
        HotKeys.unregisterAll()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, let action = self.recordingAction else { return event }
            let plain = event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty
            if Int(event.keyCode) == kVK_Escape, plain {
                self.endRecording()
                return nil
            }
            guard let shortcut = Shortcut(event: event) else {
                self.message = "Ajoute au moins ⌃, ⌥ ou ⌘ à la touche."
                return nil
            }
            self.set(shortcut, for: action)
            return nil
        }
    }

    func endRecording() {
        guard recordingAction != nil || monitor != nil else { return }
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recordingAction = nil
        report(applyShortcuts?() ?? [:])
    }

    func reset(_ action: ShortcutAction) {
        if recordingAction != nil { endRecording() }
        set(nil, for: action)
    }

    private func set(_ shortcut: Shortcut?, for action: ShortcutAction) {
        let other = ShortcutAction.allCases.first {
            $0 != action && shortcuts[$0]?.keyCode == shortcut?.keyCode && shortcuts[$0]?.modifiers == shortcut?.modifiers
        }
        if let shortcut, let other, shortcuts[other]?.keyCode == shortcut.keyCode,
           shortcuts[other]?.modifiers == shortcut.modifiers {
            message = "\(shortcut.display) est déjà pris par « \(other.title) »."
            return
        }
        action.save(shortcut)
        shortcuts[action] = action.shortcut
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recordingAction = nil
        message = nil
        report(applyShortcuts?() ?? [:])
    }

    private func report(_ accepted: [ShortcutAction: Bool]) {
        let refused = ShortcutAction.allCases.filter { accepted[$0] == false }
        if let first = refused.first, let shortcut = shortcuts[first] {
            message = "macOS refuse \(shortcut.display) : une autre app l'utilise déjà. Choisis-en un autre."
        }
    }
}

// MARK: Window

final class BullesWindow: NSWindow {
    override init(contentRect: NSRect, styleMask style: NSWindow.StyleMask, backing: NSWindow.BackingStoreType, defer flag: Bool) {
        super.init(contentRect: contentRect, styleMask: style.union([.fullSizeContentView, .miniaturizable]), backing: backing, defer: flag)
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        titlebarSeparatorStyle = .none
    }

    // The accessory recorder has no foreground application menu.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command else {
            return super.performKeyEquivalent(with: event)
        }
        switch event.charactersIgnoringModifiers {
        case "w": performClose(nil)
        case "m": performMiniaturize(nil)
        case "h": NSApp.hide(nil)
        case "q":
            let studio = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            NSRunningApplication.runningApplications(withBundleIdentifier: "app.bulles.Studio")
                .first { $0.bundleURL?.standardizedFileURL.path == studio.standardizedFileURL.path }?.terminate()
            NSApp.terminate(nil)
        default: return super.performKeyEquivalent(with: event)
        }
        return true
    }
}

private final class SettingsDragRegion: NSView {
    override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
}

final class SettingsWindowController: NSObject, NSWindowDelegate {
    let model = SettingsModel()
    private var window: NSWindow?
    private var timer: Timer?
    private var previous = [String]()
    private var protected = false
    private var loadedProvider: SpeechProvider?
    private var storedKey = ""
    private var keyLength = 0

    // Replace the rendering surface before capture starts so no queued clear-text frame can reappear.
    func protectCredentials(_ enabled: Bool) {
        guard protected != enabled else { return }
        protected = enabled
        storedKey = ""
        loadedProvider = nil
        previous = []
        guard let window else { return }
        if enabled { window.contentView = nil }
        guard window.isVisible else { return }
        if window.contentView as? RocSurface == nil { installSurface(in: window) }
        refresh()
    }
    private func installSurface(in window: NSWindow) {
        guard let resources = Bundle.main.resourceURL,
              let surface = try? RocSurface(resources: resources, engineName: "panel", onAction: { [weak self] in self?.handle($0) }) else { return }
        window.contentView = surface
        let dragRegion = SettingsDragRegion()
        dragRegion.translatesAutoresizingMaskIntoConstraints = false
        surface.addSubview(dragRegion)
        NSLayoutConstraint.activate([
            dragRegion.topAnchor.constraint(equalTo: surface.topAnchor),
            dragRegion.leadingAnchor.constraint(equalTo: surface.leadingAnchor, constant: 80),
            dragRegion.trailingAnchor.constraint(equalTo: surface.trailingAnchor),
            dragRegion.heightAnchor.constraint(equalToConstant: 30),
        ])
    }
    private let prefs = UserDefaults.standard
    func show() {
        if window == nil {
            let w = BullesWindow(contentRect: CGRect(x: 0,y: 0,width: 690,height: 720), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
            w.contentMinSize = CGSize(width: 620,height: 610)
            w.appearance = NSAppearance(named: .aqua)
            w.titleVisibility = .visible
            w.title = InterfaceLanguage.text("Réglages de Bulles")

            w.isReleasedWhenClosed = false
            w.delegate = self
            w.center()
            window = w
        }
        if let window, window.contentView as? RocSurface == nil { installSurface(in: window) }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        refresh()
        if timer == nil { timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in self?.refresh() } }
    }
    func windowDidResignKey(_ notification: Notification) { model.endRecording() }
    func windowWillClose(_ notification: Notification) { timer?.invalidate(); timer = nil; window?.contentView = nil; previous = []; loadedProvider = nil; storedKey = "" }
    private func refresh() {
        let t = InterfaceLanguage.text
        let provider = SpeechSelection.provider
        let language = prefs.string(forKey: "language") ?? "auto"
        let zoom = prefs.object(forKey: "zoom") as? Double ?? 2
        var fields = ["settings", provider.name, prefs.string(forKey: "speechModel." + provider.rawValue) ?? provider.defaultModel,
                      language == "auto" ? t("Détection automatique") : language,
                      InterfaceLanguage.choices.first { $0.0 == InterfaceLanguage.preferences.string(forKey:"language") }?.1 ?? t("Langue du système"),
                      "× \(zoom)", t(SessionStore.audioRetention.title), t(SessionStore.imageRetention.title),
                      (prefs.object(forKey:"pasteImagesToo") as? Bool ?? true) ? "●" : "○", "", "",
                      model.message ?? "", ""]
        fields += [model.accessibility, model.screen, model.microphone].map { $0 ? "Autorisé" : "Autoriser…" }
        for action in ShortcutAction.allCases { fields += [action.title, model.recordingAction == action ? t("Tape le raccourci…") : action.shortcut.display] }
        if loadedProvider != provider {
            let value = KeyStore.key(for: provider) ?? ""
            keyLength = value.utf8.count
            storedKey = protected ? "" : value
            loadedProvider = provider
        }
        fields += [protected ? "protected" : "", protected ? "" : storedKey, String(keyLength)]
        let recorder = Bundle.main.bundleURL
        let enclosingApp = recorder.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let studioRecorder = Bundle(url: enclosingApp)?.bundleIdentifier == "app.bulles.Studio"
        fields += [recorder.lastPathComponent, (studioRecorder ? enclosingApp : recorder).lastPathComponent]
        window?.title = t("Réglages de Bulles")
        guard fields != previous else { return }
        previous = fields
        (window?.contentView as? RocSurface)?.update(fields)
    }
    private func handle(_ cmd: String) {
        let provider = SpeechSelection.provider
        if cmd.hasPrefix("select ") {
            let parts = cmd.split(separator: " ").map(String.init)
            guard parts.count == 3 else { return }
            let value = parts[2]
            switch parts[1] {
            case "provider" where SpeechProvider(rawValue: value) != nil: prefs.set(value, forKey: "speechProvider")
            case "speech" where ["auto","fr","en","es","de","pt","zh","hi","ar"].contains(value): prefs.set(value,forKey:"language")
            case "language" where value == "system" || InterfaceLanguage.choices.contains(where: { $0.0 == value }):
                InterfaceLanguage.preferences.set(value,forKey:"language")
                InterfaceLanguage.preferences.synchronize()
                DistributedNotificationCenter.default().postNotificationName(Notification.Name("app.bulles.interface.language"), object: InterfaceLanguage.code, userInfo: nil, deliverImmediately: true)
                model.message = nil
            case "zoom":
                if let zoom = Double(value), (1...4).contains(zoom) { prefs.set(zoom,forKey:"zoom") }
            case "audio", "images":
                guard let rule = AudioRetention(rawValue: value), parts[1] == "audio" || rule != .none else { return }
                prefs.set(value, forKey: parts[1] == "audio" ? "audioRetention" : "imageRetention")
                SessionStore.scheduleCleanup()
            default: return
            }
            refresh()
            return
        }
        switch cmd {
        case "reset-model": prefs.removeObject(forKey: "speechModel." + provider.rawValue)
        case "paste-images": prefs.set(!(prefs.object(forKey:"pasteImagesToo") as? Bool ?? true),forKey:"pasteImagesToo")
        case let command where command.hasPrefix("key "):
            guard !protected else { return }
            let key = String(command.dropFirst(4))
            let ok = !key.isEmpty && !key.contains(where: { $0.isWhitespace }) && KeyStore.save(key, for: provider)
            if ok { loadedProvider = nil }
            model.message = InterfaceLanguage.text(ok ? "Clé enregistrée dans le trousseau." : "Échec de l’enregistrement.")
        case "accessibility": model.requestAccessibility()
        case "screen": model.requestScreen()
        case "mic": model.requestMicrophone()
        case "relaunch": model.relaunch()
        default:
            let parts = cmd.split(separator:" ",maxSplits:1)
            if parts.first == "model", parts.count == 2 { prefs.set(String(parts[1]),forKey:"speechModel." + provider.rawValue) }
            if parts.count == 2, let a = ShortcutAction(rawValue:String(parts[1])) {
                if parts[0] == "shortcut" { model.toggleRecording(a) }
                if parts[0] == "reset" { model.reset(a) }
            }
        }
        refresh()
    }
}
