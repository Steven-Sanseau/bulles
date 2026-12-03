import AppKit
import Carbon.HIToolbox

/// Global keyboard shortcuts. They need no permission.
enum HotKeys {
    private static var handlers: [UInt32: () -> Void] = [:]
    private static var references: [UInt32: EventHotKeyRef] = [:]
    private static var installed = false

    /// Returns false when macOS refuses the combination, usually because another app owns it.
    @discardableResult
    static func register(id: UInt32, keyCode: Int, modifiers: Int, handler: @escaping () -> Void) -> Bool {
        if !installed {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
                var hotKey = EventHotKeyID()
                GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                  nil, MemoryLayout<EventHotKeyID>.size, nil, &hotKey)
                HotKeys.handlers[hotKey.id]?()
                return noErr
            }, 1, &spec, nil, nil)
            installed = true
        }
        unregister(id)
        var reference: EventHotKeyRef?
        let hotKeyID = EventHotKeyID(signature: 0x424C_4C53, id: id)
        let status = RegisterEventHotKey(UInt32(keyCode), UInt32(modifiers), hotKeyID, GetApplicationEventTarget(), 0, &reference)
        guard status == noErr, let reference else { return false }
        references[id] = reference
        handlers[id] = handler
        return true
    }

    static func unregister(_ id: UInt32) {
        if let reference = references.removeValue(forKey: id) { UnregisterEventHotKey(reference) }
        handlers[id] = nil
    }

    static func unregisterAll() {
        for id in Array(references.keys) { unregister(id) }
    }
}

/// While annotating, takes the next click and a few keys away from the app under the cursor,
/// so that choosing an element does not also press it. Needs the Accessibility permission.
final class InspectTap {
    var shouldIntercept: ((CGPoint) -> Bool)?
    var onMouseDown: ((CGPoint) -> Void)?
    var onDrag: ((CGPoint) -> Bool)?
    var onMouseUp: ((CGPoint) -> Void)?
    /// Returns true when the key was used and must not reach the app.
    var onKey: ((Int64) -> Bool)?

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var swallowNextUp = false

    func start() -> Bool {
        if tap != nil { return true }
        let mask = (1 << CGEventType.leftMouseDown.rawValue) | (1 << CGEventType.leftMouseUp.rawValue)
            | (1 << CGEventType.leftMouseDragged.rawValue) | (1 << CGEventType.keyDown.rawValue)
        let callback: CGEventTapCallBack = { _, type, event, context in
            guard let context else { return Unmanaged.passUnretained(event) }
            let me = Unmanaged<InspectTap>.fromOpaque(context).takeUnretainedValue()
            return me.handle(type, event)
        }
        guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                           eventsOfInterest: CGEventMask(mask), callback: callback,
                                           userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return false }
        let runLoopSource = CFMachPortCreateRunLoopSource(nil, port, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        tap = port
        source = runLoopSource
        swallowNextUp = false
        return true
    }

    func stop() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let tap { CFMachPortInvalidate(tap) }
        tap = nil
        source = nil
    }

    private func handle(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
        case .leftMouseDown:
            guard shouldIntercept?(event.location) != false else { return Unmanaged.passUnretained(event) }
            swallowNextUp = true
            onMouseDown?(event.location)
            return nil
        case .leftMouseDragged:
            if swallowNextUp, onDrag?(event.location) == true { return nil }
        case .leftMouseUp:
            if swallowNextUp {
                swallowNextUp = false
                onMouseUp?(event.location)
                return nil
            }
        case .keyDown:
            if onKey?(event.getIntegerValueField(.keyboardEventKeycode)) == true { return nil }
        default:
            break
        }
        return Unmanaged.passUnretained(event)
    }
}
