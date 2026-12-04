@preconcurrency import AppKit
import Carbon.HIToolbox

/// Pastes a session into the app in front in two steps: the text, then the images.
///
/// Chat apps (Slack, ChatGPT, Claude) that find files on the clipboard paste only the files
/// and drop the text. Two pastes, one after the other, give both in the same message.
/// Needs the Accessibility permission, to send the paste shortcut.
enum Paster {
    /// Mark carried by the keystrokes sent from here, so that `PasteFollowUp` does not take them for the user's.
    static let marker: Int64 = 0x4255_4C4C
    /// Last check before a keystroke is sent. Tests use it to stay inside their own window.
    static var canSend: () -> Bool = { true }
    /// Number of paste keystrokes sent, for tests.
    static private(set) var sent = 0
    /// Stands in for the keystroke of a follow-up paste. Tests use it so that the result does not
    /// depend on their window keeping the keyboard focus.
    static var sendOverride: (() -> Void)?

    /// Pastes the text, then the images.
    static func paste(_ clip: Pipeline.Clip) {
        // The shortcut that started this may still be held down: ⌘V sent now would be read with those keys.
        guard !clip.text.isEmpty || !clip.images.isEmpty else { return }
        waitForModifiersReleased(until: Date().addingTimeInterval(3)) {
            Pipeline.copy(clip, .text)
            after(0.1) {
                sendPaste()
                if !clip.text.isEmpty, !clip.images.isEmpty { pasteImages(of: clip) {} }
            }
        }
    }

    /// Pastes the images just after a paste of the text, then puts the text back on the clipboard.
    static func pasteImages(of clip: Pipeline.Clip, completion: @escaping () -> Void) {
        // The app in front reads the clipboard a moment after the keystroke: do not replace it too early.
        after(0.6) {
            waitForModifiersReleased(until: Date().addingTimeInterval(3)) {
                Pipeline.copy(clip, .images)
                let ours = NSPasteboard.general.changeCount
                after(0.1) {
                    sendPaste()
                    after(1.0) {
                        // Unless something else was copied meanwhile, leave the text on the clipboard as before.
                        if NSPasteboard.general.changeCount == ours { Pipeline.copy(clip, .text) }
                        completion()
                    }
                }
            }
        }
    }

    private static func after(_ delay: TimeInterval, _ work: @escaping () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private static func waitForModifiersReleased(until deadline: Date, then work: @escaping () -> Void) {
        let held = CGEventSource.flagsState(.combinedSessionState)
            .intersection([.maskCommand, .maskControl, .maskAlternate, .maskShift])
        if held.isEmpty || Date() > deadline {
            after(0.15, work)
        } else {
            after(0.03) { waitForModifiersReleased(until: deadline, then: work) }
        }
    }

    /// - Parameter asUser: send the keystroke from the keyboard's end, unmarked, as if the user had
    ///   pressed it: `PasteFollowUp` then sees it. For tests.
    static func sendPaste(asUser: Bool = false) {
        guard canSend() else { return }
        sent += 1
        if !asUser, let sendOverride {
            sendOverride()
            return
        }
        let source = CGEventSource(stateID: .combinedSessionState)
        for keyDown in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: keyDown)
            event?.flags = .maskCommand
            if !asUser { event?.setIntegerValueField(.eventSourceUserData, value: marker) }
            event?.post(tap: asUser ? .cghidEventTap : .cgAnnotatedSessionEventTap)
        }
    }
}

/// Makes a plain ⌘V give the text and the images: while the clipboard still holds the text of a
/// session that has screenshots, each ⌘V the user presses is followed by a paste of the images.
///
/// It watches key presses only for that time, looks at nothing but ⌘V, and stops at the first
/// key press after the clipboard has changed.
final class PasteFollowUp {
    static var isEnabled: Bool {
        UserDefaults.recorder.object(forKey: "pasteImagesToo") as? Bool ?? true
    }

    /// In a terminal, pasted files become paths, and the text already gives the path of each image.
    private static let terminals: Set<String> = [
        "com.apple.Terminal", "com.googlecode.iterm2", "dev.warp.Warp-Stable", "com.mitchellh.ghostty",
        "net.kovidgoyal.kitty", "org.alacritty", "co.zeit.hyper", "com.github.wez.wezterm",
    ]

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var clip: Pipeline.Clip?
    private var armedCount = -1
    private var busy = false

    /// Call just after the text of `clip` went on the clipboard.
    @discardableResult func arm(_ clip: Pipeline.Clip) -> Bool {
        guard Self.isEnabled, !clip.text.isEmpty, !clip.images.isEmpty, AXIsProcessTrusted() else {
            disarm()
            return false
        }
        self.clip = clip
        armedCount = NSPasteboard.general.changeCount
        if tap == nil { start() }
        return tap != nil
    }

    func disarm() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let tap { CFMachPortInvalidate(tap) }
        tap = nil
        source = nil
        clip = nil
        armedCount = -1
    }

    private func start() {
        let callback: CGEventTapCallBack = { _, type, event, context in
            if let context {
                let me = Unmanaged<PasteFollowUp>.fromOpaque(context).takeUnretainedValue()
                if type == .keyDown {
                    me.keyDown(event)
                } else if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput, let tap = me.tap {
                    CGEvent.tapEnable(tap: tap, enable: true)
                }
            }
            return Unmanaged.passUnretained(event)
        }
        guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .listenOnly,
                                           eventsOfInterest: CGEventMask(1 << CGEventType.keyDown.rawValue), callback: callback,
                                           userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return }
        let runLoopSource = CFMachPortCreateRunLoopSource(nil, port, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        tap = port
        source = runLoopSource
    }

    private func keyDown(_ event: CGEvent) {
        guard !busy, let clip else { return }
        guard Self.isEnabled, NSPasteboard.general.changeCount == armedCount else {
            // Something else is on the clipboard now: nothing left to do. Not from inside the callback.
            DispatchQueue.main.async { if !self.busy, NSPasteboard.general.changeCount != self.armedCount { self.disarm() } }
            return
        }
        let modifiers = event.flags.intersection([.maskCommand, .maskControl, .maskAlternate, .maskShift])
        guard event.getIntegerValueField(.eventSourceUserData) != Paster.marker,
              event.getIntegerValueField(.keyboardEventKeycode) == Int64(kVK_ANSI_V),
              event.getIntegerValueField(.keyboardEventAutorepeat) == 0,
              modifiers == .maskCommand else { return }
        if let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier, Self.terminals.contains(front) { return }

        busy = true
        Paster.pasteImages(of: clip) { [weak self] in
            guard let self else { return }
            self.busy = false
            // The text is back on the clipboard: the next ⌘V gets the images too.
            self.armedCount = NSPasteboard.general.changeCount
        }
    }
}
