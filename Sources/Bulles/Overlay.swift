import AppKit
import RocMetal

/// Draws the highlight of the hovered element. One transparent, click-through window per screen.
private final class PenPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

enum SelectionGesture { case began, moved, ended }

final class OverlayView: NSView {
    private var stroke: [CGPoint] = []
    private var metal: RocSurface?
    override init(frame: NSRect) {
        super.init(frame: frame)
        if let resources = Bundle.main.resourceURL, let view = try? RocSurface(resources: resources, engineName: "ink", onAction: { _ in }) {
            view.frame = bounds
            view.autoresizingMask = [.width,.height]
            addSubview(view)
            metal = view
        }
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { bounds.contains(point) ? self : nil }
    var onStroke: (([CGPoint]) -> Void)?
    var onSelection: ((SelectionGesture, CGPoint) -> Void)?
    private var hold: Timer?
    private var selecting = false
    private var down: CGPoint?
    private var lastPointer: CGPoint?
    private var moved = false
    var contour = ComponentContour()
    private var interactive: Bool { onSelection != nil || onStroke != nil }
    var onEscape: (() -> Void)?
    override var acceptsFirstResponder: Bool { interactive }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { interactive }
    override func resetCursorRects() {
        super.resetCursorRects()
        if interactive { addCursorRect(bounds, cursor: .crosshair) }
    }
    override func mouseDown(with event: NSEvent) {
        hold?.invalidate()
        selecting = false
        down = screenPoint(event)
        lastPointer = down
        moved = false
        highlight = nil
        if event.clickCount == 2, onSelection != nil, let down {
            stroke = []
            needsDisplay = true
            let timer = Timer(timeInterval: 0.22, repeats: false) { [weak self] _ in
                guard let self, self.window?.isVisible == true, self.down != nil else { return }
                self.selecting = true
                self.onSelection?(.began, down)
                if let p = self.lastPointer, p != down { self.onSelection?(.moved, p) }
            }
            hold = timer
            RunLoop.main.add(timer, forMode: .common)
            return
        }
        hold = nil
        guard onStroke != nil else { return }
        let point = convert(event.locationInWindow, from: nil)
        stroke = [point]
        needsDisplay = true
    }
    override func mouseDragged(with event: NSEvent) {
        guard let down, let p = screenPoint(event) else { return }
        lastPointer = p
        if hold != nil {
            if selecting { onSelection?(.moved, p) }
            return
        }
        if hypot(p.x - down.x, p.y - down.y) >= 1 { moved = true }
        guard !stroke.isEmpty else { return }
        let point = convert(event.locationInWindow, from: nil)
        let last = stroke[stroke.count - 1]
        let before = stroke.dropLast().last ?? last
        stroke.append(point)
        let dirty = CGRect(origin: before, size: .zero).union(CGRect(origin: last, size: .zero))
            .union(CGRect(origin: point, size: .zero)).insetBy(dx: -4, dy: -4)
        setNeedsDisplay(dirty)
    }
    override func mouseUp(with event: NSEvent) {
        down = nil
        hold?.invalidate()
        if hold != nil {
            hold = nil
            if selecting, let p = screenPoint(event) { onSelection?(.ended, p) }
            selecting = false
            return
        }
        guard moved else { stroke = []; needsDisplay = true; return }
        guard let window, let onStroke, !stroke.isEmpty else { return }
        let end = convert(event.locationInWindow, from: nil)
        stroke.append(end)
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        onStroke(stroke.map {
            let global = window.convertPoint(toScreen: convert($0, to: nil))
            return CGPoint(x: global.x, y: top - global.y)
        })
        needsDisplay = true
    }
    private func screenPoint(_ event: NSEvent) -> CGPoint? {
        guard let window else { return nil }
        let p = window.convertPoint(toScreen: event.locationInWindow)
        return CGPoint(x: p.x, y: (NSScreen.screens.first?.frame.maxY ?? 0) - p.y)
    }
    override func cancelOperation(_ sender: Any?) { onEscape?() }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { onEscape?() } else { super.keyDown(with: event) }
    }
    var highlight: CGRect?
    var label = ""
    var badge: Int?

    override func draw(_ dirtyRect: NSRect) {
        func position(_ p: CGPoint) -> String { "\(Float(p.x)),\(Float(bounds.height - p.y))" }
        if !stroke.isEmpty {
            metal?.update(["pen", stroke.map(position).joined(separator: " ")])
            return
        }
        guard let highlight, highlight.intersects(bounds) else { metal?.update([]); return }
        let path = NSBezierPath(cgPath: contour.path(in: highlight)).flattened
        var contours = [String](), points = [String]()
        var point = NSPoint.zero
        for index in 0..<path.elementCount {
            switch path.element(at: index, associatedPoints: &point) {
            case .moveTo:
                if !points.isEmpty { contours.append(points.joined(separator: " ")) }
                points = [position(point)]
            case .lineTo: points.append(position(point))
            case .closePath: if let first = points.first { points.append(first) }
            default: break
            }
        }
        if !points.isEmpty { contours.append(points.joined(separator: " ")) }
        metal?.update(["component", contours.joined(separator: "|"), badge.map { "#\($0)" } ?? label,
                       position(CGPoint(x: max(0,highlight.minX), y: min(bounds.height,highlight.maxY+22)))])
    }
}

final class OverlayController {
    private var windows: [NSWindow] = []

    func show(onStroke: (([CGPoint]) -> Void)? = nil, onSelection: ((SelectionGesture, CGPoint) -> Void)? = nil, onEscape: (() -> Void)? = nil) {
        hide()
        let interactive = onStroke != nil || onSelection != nil
        for screen in NSScreen.screens {
            let window = PenPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            window.isOpaque = false
            window.backgroundColor = !interactive ? .clear : NSColor.black.withAlphaComponent(0.01)
            window.hasShadow = false
            window.ignoresMouseEvents = !interactive
            window.level = !interactive ? .screenSaver : .floating
            window.hidesOnDeactivate = false
            window.isReleasedWhenClosed = false
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            let canvas = OverlayView(frame: CGRect(origin: .zero, size: screen.frame.size))
            canvas.onSelection = onSelection
            canvas.onStroke = onStroke
            canvas.onEscape = onEscape
            window.contentView = canvas
            if interactive { window.makeFirstResponder(canvas) }
            window.setAccessibilityIdentifier(AX.overlayIdentifier)
            window.orderFrontRegardless()
            windows.append(window)
            if interactive && screen.frame.contains(NSEvent.mouseLocation) { window.makeKey() }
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
    func update(frame: CGRect?, label: String, badge: Int? = nil, contour: ComponentContour = ComponentContour()) {
        let mainHeight = NSScreen.screens.first?.frame.height ?? 0
        for window in windows {
            guard let view = window.contentView as? OverlayView else { continue }
            if let frame {
                let flipped = CGRect(x: frame.minX, y: mainHeight - frame.maxY, width: frame.width, height: frame.height)
                view.highlight = flipped.offsetBy(dx: -window.frame.minX, dy: -window.frame.minY)
            } else {
                view.highlight = nil
            }
            view.contour = contour
            view.label = label
            view.badge = badge
            view.needsDisplay = true
        }
    }
}
