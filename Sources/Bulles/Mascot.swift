import AppKit

/// The app's logo: a speech bubble with two eyes that glance up to the side, as if it were
/// looking at what is being pointed at. One set of shapes gives both the app icon and the
/// menu bar glyph. All shapes are defined in a 1024 × 1024 space with the origin at the bottom left.
enum Mascot {
    /// The bubble: a very round body with a short tail at the bottom left.
    static func bubble() -> NSBezierPath {
        let left: CGFloat = 212, right: CGFloat = 812, bottom: CGFloat = 318, top: CGFloat = 778, radius: CGFloat = 205
        let path = NSBezierPath()
        path.move(to: NSPoint(x: left + radius, y: bottom))
        path.line(to: NSPoint(x: left + radius + 6, y: bottom))
        path.curve(to: NSPoint(x: 352, y: 206),
                   controlPoint1: NSPoint(x: 428, y: 274), controlPoint2: NSPoint(x: 400, y: 232))
        path.curve(to: NSPoint(x: 540, y: bottom),
                   controlPoint1: NSPoint(x: 436, y: 228), controlPoint2: NSPoint(x: 500, y: 276))
        path.line(to: NSPoint(x: right - radius, y: bottom))
        path.appendArc(withCenter: NSPoint(x: right - radius, y: bottom + radius), radius: radius, startAngle: 270, endAngle: 360)
        path.appendArc(withCenter: NSPoint(x: right - radius, y: top - radius), radius: radius, startAngle: 0, endAngle: 90)
        path.appendArc(withCenter: NSPoint(x: left + radius, y: top - radius), radius: radius, startAngle: 90, endAngle: 180)
        path.appendArc(withCenter: NSPoint(x: left + radius, y: bottom + radius), radius: radius, startAngle: 180, endAngle: 270)
        path.close()
        return path
    }

    /// The two eyes, placed up and to the right of the centre.
    /// - Parameter bold: larger eyes, for the tiny menu bar glyph.
    static func face(bold: Bool = false) -> NSBezierPath {
        let path = NSBezierPath()
        let eye = bold ? CGSize(width: 118, height: 160) : CGSize(width: 88, height: 126)
        for x in [bold ? 462 : 480, bold ? 652 : 646] as [CGFloat] {
            path.appendOval(in: CGRect(x: x - eye.width / 2, y: 572 - eye.height / 2, width: eye.width, height: eye.height))
        }
        return path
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
        NSGradient(starting: NSColor(srgbRed: 0.95, green: 0.31, blue: 0.13, alpha: 1),
                   ending: NSColor(srgbRed: 1.0, green: 0.50, blue: 0.30, alpha: 1))!.draw(in: tile, angle: 90)

        // The character leans a little, to look alive.
        var lean = AffineTransform(translationByX: 512, byY: 512)
        lean.rotate(byDegrees: -7)
        lean.translate(x: -512, y: -500)
        let body = bubble()
        body.transform(using: lean)
        let features = face()
        features.transform(using: lean)

        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: -16), blur: 34,
                          color: NSColor(srgbRed: 0.45, green: 0.10, blue: 0.0, alpha: 0.45).cgColor)
        NSColor.white.setFill()
        body.fill()
        context.restoreGState()

        context.saveGState()
        body.addClip()
        NSGradient(starting: NSColor(srgbRed: 1.0, green: 0.93, blue: 0.89, alpha: 1), ending: .white)!
            .draw(in: body.bounds, angle: 90)
        context.restoreGState()

        NSColor(srgbRed: 0.15, green: 0.08, blue: 0.07, alpha: 1).setFill()
        features.fill()
        context.restoreGState()

        // A thin light edge on the tile.
        NSColor(white: 1, alpha: 0.22).setStroke()
        let edge = NSBezierPath(roundedRect: tile.insetBy(dx: 1.5, dy: 1.5), xRadius: 184.5, yRadius: 184.5)
        edge.lineWidth = 3
        edge.stroke()

        NSGraphicsContext.restoreGraphicsState()
        return bitmap
    }

    /// The same character for the menu bar: one colour, drawn by macOS in black or white as needed.
    static func menuBarImage(height: CGFloat = 18) -> NSImage {
        let source = bubble().bounds
        let scale = height / source.height
        let size = NSSize(width: (source.width * scale).rounded(.up), height: height)
        let image = NSImage(size: size, flipped: false) { _ in
            var fit = AffineTransform(scale: scale)
            fit.translate(x: -source.minX, y: -source.minY)
            let shape = bubble()
            shape.append(face(bold: true))
            shape.transform(using: fit)
            // Even-odd filling turns the face into holes in the bubble.
            shape.windingRule = .evenOdd
            NSColor.black.setFill()
            shape.fill()
            return true
        }
        image.isTemplate = true
        return image
    }
}
