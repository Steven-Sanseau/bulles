import AppKit

/// Draws the highlight of the hovered element. One transparent, click-through window per screen.
private final class PenPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

final class OverlayView: NSView {
    private var stroke: [CGPoint] = []
    private var ink = PenStroke()
    var onStroke: (([CGPoint]) -> Void)?
    var onEscape: (() -> Void)?
    override var acceptsFirstResponder: Bool { onStroke != nil }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { onStroke != nil }
    override func resetCursorRects() {
        super.resetCursorRects()
        if onStroke != nil { addCursorRect(bounds, cursor: .crosshair) }
    }
    override func mouseDown(with event: NSEvent) {
        guard onStroke != nil else { return }
        let point = convert(event.locationInWindow, from: nil)
        stroke = [point]
        ink = PenStroke()
        ink.append(point)
        needsDisplay = true
    }
    override func mouseDragged(with event: NSEvent) {
        guard !stroke.isEmpty else { return }
        let point = convert(event.locationInWindow, from: nil)
        let last = stroke[stroke.count - 1]
        let before = stroke.dropLast().last ?? last
        ink.append(point)
        stroke.append(point)
        let dirty = CGRect(origin: before, size: .zero).union(CGRect(origin: last, size: .zero))
            .union(CGRect(origin: point, size: .zero)).insetBy(dx: -4, dy: -4)
        setNeedsDisplay(dirty)
    }
    override func mouseUp(with event: NSEvent) {
        guard let window, let onStroke, !stroke.isEmpty else { return }
        let end = convert(event.locationInWindow, from: nil)
        stroke.append(end)
        ink.append(end)
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        onStroke(stroke.map {
            let global = window.convertPoint(toScreen: convert($0, to: nil))
            return CGPoint(x: global.x, y: top - global.y)
        })
        needsDisplay = true
    }
    override func cancelOperation(_ sender: Any?) { onEscape?() }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { onEscape?() } else { super.keyDown(with: event) }
    }
    var highlight: CGRect?
    var label = ""
    var badge: Int?

    static let accent = NSColor(calibratedRed: 1.0, green: 0.35, blue: 0.2, alpha: 1)

    override func draw(_ dirtyRect: NSRect) {
        if !stroke.isEmpty, let context = NSGraphicsContext.current?.cgContext {
            ink.draw(in: context)
            return
        }
        guard let highlight, highlight.intersects(bounds) else { return }
        let box = NSBezierPath(roundedRect: highlight.insetBy(dx: -1, dy: -1), xRadius: 5, yRadius: 5)
        Self.accent.withAlphaComponent(badge == nil ? 0.12 : 0.28).setFill()
        box.fill()
        Self.accent.setStroke()
        box.lineWidth = 2
        box.stroke()

        let text = badge.map { "Bulle \($0)" } ?? label
        guard !text.isEmpty else { return }
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12, weight: .semibold),
            .foregroundColor: NSColor.white,
        ]
        let string = NSAttributedString(string: text, attributes: attributes)
        let size = string.size()
        var pill = CGRect(x: highlight.minX, y: highlight.maxY + 6, width: size.width + 16, height: size.height + 8)
        if pill.maxY > bounds.maxY - 4 { pill.origin.y = highlight.minY - pill.height - 6 }
        if pill.minY < bounds.minY + 4 { pill.origin.y = highlight.maxY - pill.height - 6 }
        pill.origin.x = min(max(pill.minX, bounds.minX + 4), bounds.maxX - pill.width - 4)
        Self.accent.setFill()
        NSBezierPath(roundedRect: pill, xRadius: 6, yRadius: 6).fill()
        string.draw(at: CGPoint(x: pill.minX + 8, y: pill.minY + 4))
    }
}

final class OverlayController {
    private var windows: [NSWindow] = []

    func show(onStroke: (([CGPoint]) -> Void)? = nil, onEscape: (() -> Void)? = nil) {
        hide()
        for screen in NSScreen.screens {
            let window = PenPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            window.isOpaque = false
            window.backgroundColor = onStroke == nil ? .clear : NSColor.black.withAlphaComponent(0.01)
            window.hasShadow = false
            window.ignoresMouseEvents = onStroke == nil
            window.level = onStroke == nil ? .screenSaver : .floating
            window.hidesOnDeactivate = false
            window.isReleasedWhenClosed = false
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            let canvas = OverlayView(frame: CGRect(origin: .zero, size: screen.frame.size))
            canvas.onStroke = onStroke
            canvas.onEscape = onEscape
            window.contentView = canvas
            if onStroke != nil { window.makeFirstResponder(canvas) }
            window.setAccessibilityIdentifier(AX.overlayIdentifier)
            window.orderFrontRegardless()
            windows.append(window)
            if onStroke != nil && screen.frame.contains(NSEvent.mouseLocation) { window.makeKey() }
        }
    }

    /// The highlight windows, to keep them out of screenshots.
    var windowIDs: Set<CGWindowID> {
        Set(windows.map { CGWindowID($0.windowNumber) })
    }

    func hide() {
        windows.forEach { $0.close() }
        windows = []
    }

    /// - Parameter frame: the element's frame in global points with a top-left origin.
    func update(frame: CGRect?, label: String, badge: Int? = nil) {
        let mainHeight = NSScreen.screens.first?.frame.height ?? 0
        for window in windows {
            guard let view = window.contentView as? OverlayView else { continue }
            if let frame {
                let flipped = CGRect(x: frame.minX, y: mainHeight - frame.maxY, width: frame.width, height: frame.height)
                view.highlight = flipped.offsetBy(dx: -window.frame.minX, dy: -window.frame.minY)
            } else {
                view.highlight = nil
            }
            view.label = label
            view.badge = badge
            view.needsDisplay = true
        }
    }
}
