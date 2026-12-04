import AppKit

enum Mascot {
    // A single pen stroke in a 1024-point coordinate system, shared by both marks.
    private static func gesture() -> NSBezierPath {
        let path = NSBezierPath()
        path.move(to: CGPoint(x: 624, y: 680))
        path.curve(to: CGPoint(x: 262, y: 514), controlPoint1: CGPoint(x: 482, y: 708), controlPoint2: CGPoint(x: 303, y: 632))
        path.curve(to: CGPoint(x: 392, y: 334), controlPoint1: CGPoint(x: 212, y: 389), controlPoint2: CGPoint(x: 274, y: 332))
        path.curve(to: CGPoint(x: 753, y: 507), controlPoint1: CGPoint(x: 550, y: 324), controlPoint2: CGPoint(x: 700, y: 397))
        path.curve(to: CGPoint(x: 701, y: 650), controlPoint1: CGPoint(x: 798, y: 598), controlPoint2: CGPoint(x: 757, y: 643))
        path.lineCapStyle = .round
        return path
    }

    private static func drawGesture(template: Bool) {
        let ink: NSColor = template ? .black : NSColor(srgbRed: 0.98, green: 0.33, blue: 0.12, alpha: 1)
        let path = gesture()
        path.lineWidth = template ? 64 : 46
        ink.setStroke()
        path.stroke()
        let tip = CGPoint(x: 701, y: 650)
        func dot(_ radius: CGFloat, _ color: NSColor) {
            color.setFill()
            NSBezierPath(ovalIn: CGRect(x: tip.x-radius, y: tip.y-radius, width: 2*radius, height: 2*radius)).fill()
        }
        if !template { dot(79, ink.withAlphaComponent(0.23)) }
        dot(template ? 56 : 45, ink)
    }

    /// The app icon on the standard macOS tile.
    static func appIcon(side: Int = 1024) -> NSBitmapImageRep {
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8,
                                      samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        bitmap.size = NSSize(width: side, height: side)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        let context = NSGraphicsContext.current!.cgContext
        context.scaleBy(x: CGFloat(side) / 1024, y: CGFloat(side) / 1024)

        let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
        let tilePath = NSBezierPath(roundedRect: tile, xRadius: 186, yRadius: 186)

        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: NSColor(white: 0, alpha: 0.3).cgColor)
        NSColor.black.setFill()
        tilePath.fill()
        context.restoreGState()

        context.saveGState()
        tilePath.addClip()
        NSGradient(starting: NSColor(white: 0.075, alpha: 1), ending: NSColor(white: 0.17, alpha: 1))!.draw(in: tile, angle: 90)
        drawGesture(template: false)
        context.restoreGState()

        // A thin light edge on the tile.
        NSColor(white: 1, alpha: 0.22).setStroke()
        let edge = NSBezierPath(roundedRect: tile.insetBy(dx: 1.5, dy: 1.5), xRadius: 184.5, yRadius: 184.5)
        edge.lineWidth = 3
        edge.stroke()

        NSGraphicsContext.restoreGraphicsState()
        return bitmap
    }

    static func menuBarImage(height: CGFloat = 18) -> NSImage {
        let source = CGRect(x: 192, y: 245, width: 640, height: 530)
        let scale = height / source.height
        let image = NSImage(size: CGSize(width: ceil(source.width * scale), height: height), flipped: false) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.saveGState()
            context.scaleBy(x: scale, y: scale)
            context.translateBy(x: -source.minX, y: -source.minY)
            drawGesture(template: true)
            context.restoreGState()
            return true
        }
        image.isTemplate = true
        return image
    }
}
