import AppKit
import BullesCore
import ImageIO
import ScreenCaptureKit
import UniformTypeIdentifiers

/// Takes the zoomed screenshot around the cursor and marks the annotated element on it.
enum Capture {
    enum Failure: LocalizedError {
        case noDisplay
        case write

        var errorDescription: String? {
            switch self {
            case .noDisplay: return "Aucun écran trouvé sous le curseur."
            case .write: return "La capture n'a pas pu être enregistrée."
            }
        }
    }

    /// - Parameters:
    ///   - cursor: global point, top-left origin.
    ///   - element: frame of the annotated element in the same coordinates.
    ///   - hideOwnWindows: leave every Bulles window out of the picture. False when the annotated
    ///     element is in Bulles itself: then only the highlight windows are left out.
    ///   - overlayWindows: the highlight windows.
    static func shot(cursor: CGPoint, element: CGRect?, badge: Int, zoom: CGFloat,
                     hideOwnWindows: Bool, overlayWindows: Set<CGWindowID>, stroke: [CGPoint] = [], to url: URL) async throws {
        var displayID: CGDirectDisplayID = 0
        var count: UInt32 = 0
        guard CGGetDisplaysWithPoint(cursor, 1, &displayID, &count) == .success, count > 0 else { throw Failure.noDisplay }
        let bounds = CGDisplayBounds(displayID)

        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first(where: { $0.displayID == displayID }) else { throw Failure.noDisplay }
        // Our own overlay must not appear in the picture: the marks are drawn afterwards.
        let filter: SCContentFilter
        if hideOwnWindows {
            let ownApp = content.applications.filter { $0.processID == getpid() }
            filter = SCContentFilter(display: display, excludingApplications: ownApp, exceptingWindows: [])
        } else {
            filter = SCContentFilter(display: display, excludingWindows: content.windows.filter { overlayWindows.contains($0.windowID) })
        }

        let requested = Framing.region(cursor: cursor, element: element, display: bounds, zoom: zoom)
        let region = stroke.reduce(requested) { $0.union(CGRect(origin: $1, size: CGSize(width: 1, height: 1)).insetBy(dx: -8, dy: -8)) }.intersection(bounds)
        let scale = CGFloat(filter.pointPixelScale)
        let configuration = SCStreamConfiguration()
        configuration.sourceRect = region.offsetBy(dx: -bounds.minX, dy: -bounds.minY)
        configuration.width = Int(region.width * scale)
        configuration.height = Int(region.height * scale)
        configuration.showsCursor = true
        configuration.captureResolution = .best

        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
        let local = element.map { $0.offsetBy(dx: -region.minX, dy: -region.minY) }
        let cursorLocal = CGPoint(x: cursor.x - region.minX, y: cursor.y - region.minY)
        let marked = mark(image, element: local, cursor: cursorLocal, badge: badge, scale: scale, stroke: stroke.map { CGPoint(x: $0.x - region.minX, y: $0.y - region.minY) }) ?? image

        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw Failure.write
        }
        CGImageDestinationAddImage(destination, marked, nil)
        guard CGImageDestinationFinalize(destination) else { throw Failure.write }
    }

    /// Draws the element outline and the bubble number. `element` and `cursor` are in points
    /// relative to the top left of the captured region; `scale` is pixels per point.
    private static func mark(_ image: CGImage, element: CGRect?, cursor: CGPoint, badge: Int, scale: CGFloat, stroke: [CGPoint]) -> CGImage? {
        let width = image.width
        let height = image.height
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))

        let accent = CGColor(srgbRed: 1.0, green: 0.35, blue: 0.2, alpha: 1)
        func toPixels(_ rect: CGRect) -> CGRect {
            CGRect(x: rect.minX * scale, y: CGFloat(height) - rect.maxY * scale,
                   width: rect.width * scale, height: rect.height * scale)
        }

        if stroke.count > 1 {
            context.setStrokeColor(CGColor(srgbRed: 1, green: 0.18, blue: 0.2, alpha: 1))
            context.setLineWidth(3 * scale)
            context.setLineCap(.round)
            context.setLineJoin(.round)
            context.addLines(between: stroke.map { CGPoint(x: $0.x * scale, y: CGFloat(height) - $0.y * scale) })
            context.strokePath()
        }

        var anchor = CGPoint(x: cursor.x * scale, y: CGFloat(height) - cursor.y * scale)
        if let element {
            let box = toPixels(element).insetBy(dx: -2 * scale, dy: -2 * scale)
            context.setStrokeColor(accent)
            context.setLineWidth(3 * scale)
            context.addPath(CGPath(roundedRect: box, cornerWidth: 6 * scale, cornerHeight: 6 * scale, transform: nil))
            context.strokePath()
            anchor = CGPoint(x: box.minX, y: box.maxY)
        }

        let radius = 13 * scale
        anchor.x = min(max(anchor.x, radius), CGFloat(width) - radius)
        anchor.y = min(max(anchor.y, radius), CGFloat(height) - radius)
        context.setFillColor(accent)
        context.fillEllipse(in: CGRect(x: anchor.x - radius, y: anchor.y - radius, width: 2 * radius, height: 2 * radius))
        context.setStrokeColor(CGColor(gray: 1, alpha: 1))
        context.setLineWidth(1.5 * scale)
        context.strokeEllipse(in: CGRect(x: anchor.x - radius, y: anchor.y - radius, width: 2 * radius, height: 2 * radius))

        let number = NSAttributedString(string: "\(badge)", attributes: [
            .font: NSFont.systemFont(ofSize: 14 * scale, weight: .bold),
            .foregroundColor: NSColor.white,
        ])
        let previous = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        let size = number.size()
        number.draw(at: CGPoint(x: anchor.x - size.width / 2, y: anchor.y - size.height / 2))
        NSGraphicsContext.current = previous

        return context.makeImage()
    }
}
