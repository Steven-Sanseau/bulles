import CoreGraphics

/// Finish each quadratic at the midpoint of two samples. Keep a short straight
/// tail so the visible tip always reaches the current pointer position.
final class PenStroke {
    private let curve = CGMutablePath()
    private var last: CGPoint?
    private var hasLength = false

    func append(_ point: CGPoint) {
        guard let last else {
            curve.move(to: point)
            self.last = point
            return
        }
        guard point != last else { return }
        let middle = CGPoint(x: (last.x + point.x) / 2, y: (last.y + point.y) / 2)
        curve.addQuadCurve(to: middle, control: last)
        self.last = point
        hasLength = true
    }

    func draw(in context: CGContext) {
        guard let last else { return }
        context.saveGState()
        defer { context.restoreGState() }
        context.setShouldAntialias(true)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        let red = CGColor(srgbRed: 1, green: 0.18, blue: 0.2, alpha: 1)
        for (width, color) in [(4.5, CGColor(gray: 1, alpha: 0.78)), (3.0, red)] {
            if hasLength {
                context.setStrokeColor(color)
                context.setLineWidth(width)
                context.addPath(curve)
                context.addLine(to: last)
                context.strokePath()
            } else {
                context.setFillColor(color)
                context.fillEllipse(in: CGRect(x: last.x - width / 2, y: last.y - width / 2, width: width, height: width))
            }
        }
    }
}
