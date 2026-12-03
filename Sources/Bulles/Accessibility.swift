import AppKit
@preconcurrency import ApplicationServices
import BullesCore

/// Reads the interface element under a screen point through the macOS accessibility API.
/// All points and frames are global, with the origin at the top left of the main display.
enum AX {
    private static let system: AXUIElement = {
        let element = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(element, 0.25)
        return element
    }()

    private static var preparedPIDs = Set<pid_t>()
    private static let lock = NSLock()

    /// Browsers that only build the accessibility tree of web pages on request.
    private static let chromiumBundles: Set<String> = [
        "com.google.Chrome", "com.google.Chrome.canary", "com.brave.Browser", "com.microsoft.edgemac",
        "company.thebrowser.Browser", "com.vivaldi.Vivaldi", "org.chromium.Chromium", "com.operasoftware.Opera",
    ]

    static func cursor() -> CGPoint {
        CGEvent(source: nil)?.location ?? .zero
    }

    static func copy(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }

    static func string(_ element: AXUIElement, _ name: String) -> String? {
        guard let text = copy(element, name) as? String else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    static func child(_ element: AXUIElement, _ name: String) -> AXUIElement? {
        guard let value = copy(element, name), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    static func parent(_ element: AXUIElement) -> AXUIElement? {
        child(element, kAXParentAttribute)
    }

    static func role(_ element: AXUIElement) -> String {
        string(element, kAXRoleAttribute) ?? "AXUnknown"
    }

    static func pid(_ element: AXUIElement) -> pid_t {
        var pid: pid_t = 0
        AXUIElementGetPid(element, &pid)
        return pid
    }

    static func frame(_ element: AXUIElement) -> CGRect? {
        guard let position = copy(element, kAXPositionAttribute), let size = copy(element, kAXSizeAttribute),
              CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero
        var extent = CGSize.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &point),
              AXValueGetValue(size as! AXValue, .cgSize, &extent),
              extent.width > 0, extent.height > 0 else { return nil }
        return CGRect(origin: point, size: extent)
    }

    static func element(at point: CGPoint) -> AXUIElement? {
        var found: AXUIElement?
        if AXUIElementCopyElementAtPosition(system, Float(point.x), Float(point.y), &found) == .success, let found {
            if pid(found) != getpid() {
                prepare(pid(found))
                return found
            }
            // Bulles's own windows can be annotated like any other; only the highlight itself is skipped.
            if !isOverlay(found) { return found }
        }
        // The system-wide lookup failed or hit the highlight: ask the app that owns the window below.
        guard let owner = topWindowOwner(at: point) else { return nil }
        prepare(owner)
        let app = AXUIElementCreateApplication(owner)
        AXUIElementSetMessagingTimeout(app, 0.25)
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(app, Float(point.x), Float(point.y), &hit) == .success else { return nil }
        return hit
    }

    static func selectionDepth(from a: CGPoint, to b: CGPoint, count: Int) -> Int {
        min(count - 1, Int(hypot(b.x - a.x, b.y - a.y) / 42))
    }

    static func selectionLevels(at point: CGPoint, excluding windows: Set<CGWindowID>)
        -> [(element: AXUIElement, frame: CGRect, label: String, contour: ComponentContour)] {
        var levels: [(element: AXUIElement, frame: CGRect, label: String, contour: ComponentContour)] = []
        var node = AX.element(at: point)
        if node.map(AX.pid) == getpid(), let owner = topWindowOwner(at: point, excluding: windows), owner != getpid() {
            let app = AXUIElementCreateApplication(owner)
            prepare(owner)
            AXUIElementSetMessagingTimeout(app, 0.25)
            var hit: AXUIElement?
            if AXUIElementCopyElementAtPosition(app, Float(point.x), Float(point.y), &hit) == .success { node = hit }
        }
        for _ in 0..<32 {
            guard let element = node, AX.role(element) != "AXApplication" else { break }
            if let frame = AX.frame(element), frame.contains(point),
               levels.last.map({ frame.contains($0.frame) && $0.frame != frame }) ?? true {
                let value = copy(element, "AXPath")
                var path = (value as? NSBezierPath)?.cgPath
                if let value, CFGetTypeID(value) == CGPath.typeID { path = (value as! CGPath) }
                levels.append((element, frame, AX.label(element, frame: frame), ComponentContour(path)))
            }
            node = AX.parent(element)
        }
        return levels
    }

    /// True when macOS gives the application itself in place of its windows. Then no element of that
    /// app can be found. AppKit does this for every app while it believes the lock screen is up:
    /// it reads the notify states `com.apple.sessionagent.shieldWindowIsShowing` and
    /// `com.apple.sessionagent.screenLockUIIsShowing`, and only gives out windows above level 2000.
    /// Both states were once left at 1 by a logout that happened while the lock screen was showing.
    static func windowsAreHidden(of element: AXUIElement) -> Bool {
        let app = AXUIElementCreateApplication(pid(element))
        guard let windows = copy(app, kAXWindowsAttribute) as? [AXUIElement], let first = windows.first else { return false }
        return role(first) == "AXApplication"
    }

    /// Every step of the lookup at a point, as text, to find out why an element is not found.
    static func diagnose(at point: CGPoint) -> String {
        var lines = ["point \(Int(point.x)),\(Int(point.y))  own pid \(getpid())  trusted \(AXIsProcessTrusted())"]
        func describe(_ element: AXUIElement) -> String {
            "pid \(pid(element)) \(NSRunningApplication(processIdentifier: pid(element))?.localizedName ?? "?") role \(role(element)) frame \(frame(element).map { NSStringFromRect($0) } ?? "none")"
        }
        var found: AXUIElement?
        let started = Date()
        let status = AXUIElementCopyElementAtPosition(system, Float(point.x), Float(point.y), &found)
        lines.append("system-wide: status \(status.rawValue) in \(Int(Date().timeIntervalSince(started) * 1000)) ms  " + (found.map(describe) ?? "nothing"))
        if let found, pid(found) == getpid() { lines.append("  own element, overlay: \(isOverlay(found))") }
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        let windows = (CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]]) ?? []
        for window in windows {
            guard let bounds = window[kCGWindowBounds as String] as? NSDictionary, let rect = CGRect(dictionaryRepresentation: bounds),
                  rect.contains(point) else { continue }
            lines.append("  window at point: layer \(window[kCGWindowLayer as String] ?? "?") owner \(window[kCGWindowOwnerName as String] ?? "?") pid \(window[kCGWindowOwnerPID as String] ?? "?") alpha \(window[kCGWindowAlpha as String] ?? "?") \(Int(rect.width))x\(Int(rect.height))")
            if lines.count > 12 { break }
        }
        if let owner = topWindowOwner(at: point) {
            let app = AXUIElementCreateApplication(owner)
            var hit: AXUIElement?
            let begun = Date()
            let appStatus = AXUIElementCopyElementAtPosition(app, Float(point.x), Float(point.y), &hit)
            lines.append("app-level on pid \(owner): status \(appStatus.rawValue) in \(Int(Date().timeIntervalSince(begun) * 1000)) ms  " + (hit.map(describe) ?? "nothing"))
        } else {
            lines.append("app-level: no ordinary window at the point")
        }
        if let result = element(at: point) {
            lines.append("result: " + describe(result) + "  windows hidden by macOS: \(windowsAreHidden(of: result))")
        } else {
            lines.append("result: nothing")
        }
        return lines.joined(separator: "\n")
    }

    static let overlayIdentifier = "app.bulles.overlay"

    private static func isOverlay(_ element: AXUIElement) -> Bool {
        let window = role(element) == "AXWindow" ? element : child(element, kAXWindowAttribute)
        return window.flatMap { string($0, "AXIdentifier") } == overlayIdentifier
    }

    private static func topWindowOwner(at point: CGPoint, excluding windowsToSkip: Set<CGWindowID> = []) -> pid_t? {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let windows = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else { return nil }
        for window in windows {
            guard let layer = window[kCGWindowLayer as String] as? Int, layer == 0,
                  let id = window[kCGWindowNumber as String] as? CGWindowID, !windowsToSkip.contains(id),
                  let owner = window[kCGWindowOwnerPID as String] as? pid_t, (owner != getpid() || !windowsToSkip.isEmpty),
                  let bounds = window[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: bounds), rect.contains(point) else { continue }
            return owner
        }
        return nil
    }

    /// Asks Electron apps and Chromium browsers to expose their web content, once per process.
    private static func prepare(_ pid: pid_t) {
        lock.lock()
        let isNew = preparedPIDs.insert(pid).inserted
        lock.unlock()
        guard isNew else { return }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        if let bundle = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier, chromiumBundles.contains(bundle) {
            AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
        }
    }

    static func name(_ element: AXUIElement) -> String? {
        let candidate = string(element, kAXTitleAttribute) ?? string(element, kAXDescriptionAttribute)
            ?? (role(element) == "AXStaticText" ? string(element, kAXValueAttribute) : nil)
        return candidate.map { String($0.prefix(120)) }
    }

    /// Short text for the on-screen label while hovering.
    static func label(_ element: AXUIElement, frame: CGRect?) -> String {
        var text = MarkdownExporter.roleName(role(element))
        if let name = name(element) { text += " « \(name.prefix(40)) »" }
        if let frame { text += "  \(Int(frame.width)) × \(Int(frame.height))" }
        return text
    }

    /// Full description, read once when the element is annotated.
    static func describe(_ element: AXUIElement) -> ElementInfo {
        let process = pid(element)
        let app = NSRunningApplication(processIdentifier: process)
        let elementRole = role(element)
        var info = ElementInfo(app: app?.localizedName ?? "Application \(process)", role: elementRole)
        info.bundleID = app?.bundleIdentifier
        info.name = name(element)
        if let value = string(element, kAXValueAttribute) { info.value = String(value.prefix(300)) }
        info.domID = string(element, "AXDOMIdentifier")
        info.domClasses = (copy(element, "AXDOMClassList") as? [String]) ?? []
        if let rect = frame(element) {
            info.frame = Frame(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height)
        }
        if let window = child(element, kAXWindowAttribute) {
            info.windowTitle = string(window, kAXTitleAttribute)
        }

        var path: [String] = []
        var current: AXUIElement? = element
        var depth = 0
        while let node = current, depth < 12 {
            let nodeRole = role(node)
            if nodeRole == "AXApplication" { break }
            if depth < 8 {
                var step = nodeRole
                if let id = string(node, "AXDOMIdentifier") { step += "#" + id }
                if let classes = copy(node, "AXDOMClassList") as? [String], !classes.isEmpty {
                    step += "." + classes.prefix(3).joined(separator: ".")
                }
                path.insert(step, at: 0)
            }
            if nodeRole == "AXWebArea", info.url == nil, let url = copy(node, "AXURL") as? URL {
                info.url = url.absoluteString
            }
            current = parent(node)
            depth += 1
        }
        info.path = path
        return info
    }
}
