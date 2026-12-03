@preconcurrency import AppKit
import AVFoundation
import BullesCore
import Carbon.HIToolbox
import SwiftUI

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

    var id: UInt32 {
        switch self {
        case .record: return 1
        case .annotate: return 2
        case .panel: return 3
        case .paste: return 4
        }
    }

    var title: String {
        switch self {
        case .record: return "Démarrer / arrêter l'enregistrement"
        case .annotate: return "Annoter un élément"
        case .panel: return "Masquer / afficher le panneau"
        case .paste: return "Coller le dernier : texte puis images"
        }
    }

    var fallback: Shortcut {
        switch self {
        case .record: return Shortcut(keyCode: kVK_ANSI_R, modifiers: controlKey | optionKey, display: "⌃⌥R")
        case .annotate: return Shortcut(keyCode: kVK_ANSI_B, modifiers: controlKey | optionKey, display: "⌃⌥B")
        case .panel: return Shortcut(keyCode: kVK_ANSI_H, modifiers: controlKey | optionKey, display: "⌃⌥H")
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
        if !AXIsProcessTrustedWithOptions(prompt) { openPane("Privacy_Accessibility") }
    }

    func requestScreen() {
        if !CGRequestScreenCaptureAccess() { openPane("Privacy_ScreenCapture") }
    }

    func requestMicrophone() {
        if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
            AVCaptureDevice.requestAccess(for: .audio) { _ in
                DispatchQueue.main.async { self.refresh() }
            }
        } else {
            openPane("Privacy_Microphone")
        }
    }

    private func openPane(_ pane: String) {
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

struct SettingsView: View {
    @ObservedObject var model: SettingsModel
    @AppStorage("speechProvider") private var providerID = SpeechSelection.provider.rawValue
    @AppStorage("jevEnabled") private var jevEnabled = false
    @State private var jevKey = ""
    @State private var jevStatus = ""
    @AppStorage("zoom") private var zoom = 2.0
    @AppStorage("language") private var language = "auto"
    @AppStorage("pasteImagesToo") private var pasteImagesToo = true
    @AppStorage("audioRetention") private var audioRetention = AudioRetention.fallback.rawValue

    var body: some View {
        ScrollView { settingsContent }.frame(width: 560, height: min(710, (NSScreen.main?.visibleFrame.height ?? 760) - 60))
    }

    private var settingsContent: some View {
        VStack(alignment: .leading, spacing: 16) {
            GroupBox("Autorisations macOS") {
                VStack(alignment: .leading, spacing: 10) {
                    permission("Accessibilité", "Voir l'élément sous la souris et prendre le clic d'annotation.",
                               model.accessibility) { model.requestAccessibility() }
                    permission("Enregistrement de l'écran", "Prendre la capture zoomée autour de la souris.",
                               model.screen) { model.requestScreen() }
                    permission("Micro", "Enregistrer ta voix.", model.microphone) { model.requestMicrophone() }
                    Divider()
                    HStack {
                        Text("Une autorisation activée mais encore rouge ici ? Relance Bulles.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Relancer Bulles") { model.relaunch() }
                    }
                }
                .padding(6)
            }

            GroupBox("Raccourcis") {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(ShortcutAction.allCases, id: \.self) { action in
                        HStack {
                            Text(action.title)
                            Spacer()
                            Button {
                                model.toggleRecording(action)
                            } label: {
                                Text(model.recordingAction == action ? "Tape le raccourci…" : (model.shortcuts[action]?.display ?? ""))
                                    .frame(minWidth: 130)
                            }
                            Button("Par défaut") { model.reset(action) }
                        }
                    }
                    if let message = model.message {
                        Text(message).font(.caption).foregroundStyle(.red)
                    } else {
                        Text("Clique sur un raccourci puis tape la nouvelle combinaison. Esc annule.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(6)
            }

            GroupBox("Capture et transcription") {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Zoom de la capture")
                        Slider(value: $zoom, in: 1...4, step: 0.5)
                        Text("× " + String(format: "%.1f", zoom)).monospacedDigit().frame(width: 44, alignment: .trailing)
                    }
                    Picker("Transcription", selection: $providerID) {
                        ForEach(SpeechProvider.allCases, id: \.rawValue) { Text($0.name).tag($0.rawValue) }
                    }
                    if let provider = SpeechProvider(rawValue: providerID) {
                        ProviderSettings(provider: provider).id(provider)
                    }
                    Toggle("Vérifier les captures avec Jev", isOn: $jevEnabled)
                    if jevEnabled {
                        Text("À l’arrêt, Bulles envoie à TypeSafe chaque remarque annotée et jusqu’à deux captures proches.")
                            .font(.caption).fixedSize(horizontal: false, vertical: true)
                        HStack {
                            SecureField("Clé TypeSafe", text: $jevKey)
                            Button("Enregistrer la clé") {
                                if KeyStore.saveJev(jevKey) {
                                    jevKey = ""
                                    jevStatus = "Clé enregistrée."
                                } else { jevStatus = "Échec de l’enregistrement." }
                            }.disabled(jevKey.isEmpty)
                            Link("Console TypeSafe", destination: URL(string: "https://console.typesafe.ai/keys")!)
                        }
                        if !jevStatus.isEmpty { Text(jevStatus).font(.caption) }
                    }
                    Picker("Langue parlée", selection: $language) {
                        Text("Détection automatique").tag("auto")
                        Text("Français").tag("fr")
                        Text("Anglais").tag("en")
                    }
                    Toggle("Avec ⌘V, coller les images juste après le texte", isOn: $pasteImagesToo)
                    Text("Les apps de discussion ne prennent pas texte et images d'un seul collage : Bulles enchaîne les deux. Sans effet dans un terminal.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Picker("Audio des enregistrements", selection: $audioRetention) {
                        ForEach(AudioRetention.allCases, id: \.rawValue) { Text($0.title).tag($0.rawValue) }
                    }
                    // The choice applies at once, also to the recordings already made.
                    .onChange(of: audioRetention) { _, _ in SessionStore.cleanAudio() }
                    Text("Le texte et les captures restent ; seul le son est supprimé.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(6)
            }
        }
        .padding(20)
        .frame(width: 540)
    }

    private func permission(_ title: String, _ detail: String, _ granted: Bool, request: @escaping () -> Void) -> some View {
        HStack(spacing: 10) {
            Image(systemName: granted ? "checkmark.circle.fill" : "xmark.circle.fill")
                .foregroundStyle(granted ? Color.green : Color.red)
                .font(.title3)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if granted {
                Text("Autorisé").foregroundStyle(.secondary)
            } else {
                Button("Autoriser…", action: request)
            }
        }
    }
}

final class SettingsWindowController: NSObject, NSWindowDelegate {
    let model = SettingsModel()
    private var window: NSWindow?

    func show() {
        if window == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(model: model)))
            window.title = "Réglages de Bulles"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.center()
            self.window = window
        }
        model.refresh()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowDidResignKey(_ notification: Notification) {
        model.endRecording()
    }
}

private struct ProviderSettings: View {
    let provider: SpeechProvider
    @AppStorage private var model: String
    @State private var key = ""
    @State private var status = ""
    init(provider: SpeechProvider) {
        self.provider = provider
        _model = AppStorage(wrappedValue: provider.defaultModel, "speechModel." + provider.rawValue)
    }
    var body: some View {
        if !provider.defaultModel.isEmpty { TextField("Modèle", text: $model, prompt: Text(provider.defaultModel)) }
        HStack {
            SecureField("Clé " + provider.name, text: $key)
            Button("Enregistrer") {
                if KeyStore.save(key, for: provider) {
                    key = ""
                    status = "Clé enregistrée dans le trousseau."
                } else { status = "Échec de l’enregistrement." }
            }.disabled(key.isEmpty)
        }
        if !status.isEmpty { Text(status).font(.caption) }
    }
}
