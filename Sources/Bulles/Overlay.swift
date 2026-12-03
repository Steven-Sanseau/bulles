import AppKit

/// Draws the highlight of the hovered element. One transparent, click-through window per screen.
final class OverlayView: NSView {
    var stroke: [CGPoint] = []
    var highlight: CGRect?
    var label = ""
    var badge: Int?

    static let accent = NSColor(calibratedRed: 1.0, green: 0.35, blue: 0.2, alpha: 1)

    override func draw(_ dirtyRect: NSRect) {
        if let first = stroke.first {
            let path = NSBezierPath()
            path.move(to: first)
            stroke.dropFirst().forEach { path.line(to: $0) }
            path.lineWidth = 3
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            NSColor.systemRed.setStroke()
            path.stroke()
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

    func show() {
        hide()
        for screen in NSScreen.screens {
            let window = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.isOpaque = false
            window.backgroundColor = .clear
            window.hasShadow = false
            window.ignoresMouseEvents = true
            window.level = .screenSaver
            window.isReleasedWhenClosed = false
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            window.contentView = OverlayView(frame: CGRect(origin: .zero, size: screen.frame.size))
            window.setAccessibilityIdentifier(AX.overlayIdentifier)
            window.orderFrontRegardless()
            windows.append(window)
        }
    }

    /// The highlight windows, to keep them out of screenshots.
    var windowIDs: Set<CGWindowID> {
        Set(windows.map { CGWindowID($0.windowNumber) })
    }

    func setStroke(_ points: [CGPoint]) {
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        for window in windows {
            guard let view = window.contentView as? OverlayView else { continue }
            view.stroke = points.map { CGPoint(x: $0.x - window.frame.minX, y: top - $0.y - window.frame.minY) }
            view.needsDisplay = true
        }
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
