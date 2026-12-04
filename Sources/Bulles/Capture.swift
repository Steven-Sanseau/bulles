import AppKit
import BullesCore
import ImageIO
import ScreenCaptureKit
import UniformTypeIdentifiers

/// Takes the zoomed screenshot around the cursor and marks the annotated element on it.
enum Capture {
    enum Failure: LocalizedError {
        case noDisplay
        case frameUnavailable
        case outsideRecording
        case write

        var errorDescription: String? {
            switch self {
            case .noDisplay: return "Aucun écran trouvé sous le curseur."
            case .frameUnavailable: return "La première image vidéo n’est pas encore disponible."
            case .outsideRecording: return "Annotez l’écran partagé pour capturer cette zone."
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
                     frame: SpecMovie.Frame? = nil, hideOwnWindows: Bool, overlayWindows: Set<CGWindowID>, stroke: [CGPoint] = [], contour: ComponentContour = ComponentContour(), to url: URL) async throws {
        var displayID: CGDirectDisplayID = 0
        let bounds: CGRect
        if let frame {
            guard frame.bounds.contains(cursor) else { throw Failure.outsideRecording }
            bounds = frame.bounds
        } else {
            var count: UInt32 = 0
            guard CGGetDisplaysWithPoint(cursor, 1, &displayID, &count) == .success, count > 0 else { throw Failure.noDisplay }
            bounds = CGDisplayBounds(displayID)
        }

        let region = Framing.strokeRegion(stroke, display: bounds) ?? Framing.region(cursor: cursor, element: element, display: bounds, zoom: zoom)
        let image: CGImage
        let scale: CGFloat
        if let frame {
            (image, scale) = try frame.crop(region)
        } else {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard let display = content.displays.first(where: { $0.displayID == displayID }) else { throw Failure.noDisplay }
            let filter: SCContentFilter
            if hideOwnWindows {
                let ownApp = content.applications.filter { $0.processID == getpid() }
                filter = SCContentFilter(display: display, excludingApplications: ownApp, exceptingWindows: [])
            } else {
                filter = SCContentFilter(display: display, excludingWindows: content.windows.filter { overlayWindows.contains($0.windowID) })
            }
            scale = CGFloat(filter.pointPixelScale)
            let configuration = SCStreamConfiguration()
            configuration.sourceRect = region.offsetBy(dx: -bounds.minX, dy: -bounds.minY)
            configuration.width = Int(region.width * scale)
            configuration.height = Int(region.height * scale)
            configuration.showsCursor = true
            configuration.captureResolution = .best
            image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
        }
        let local = element.map { $0.offsetBy(dx: -region.minX, dy: -region.minY) }
        let cursorLocal = CGPoint(x: cursor.x - region.minX, y: cursor.y - region.minY)
        let marked = mark(image, element: local, cursor: cursorLocal, badge: badge, scale: scale, contour: contour, stroke: stroke.map { CGPoint(x: $0.x - region.minX, y: $0.y - region.minY) }) ?? image

        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw Failure.write
        }
        CGImageDestinationAddImage(destination, marked, nil)
        guard CGImageDestinationFinalize(destination) else { throw Failure.write }
    }

    /// Draws the element outline and the bubble number. `element` and `cursor` are in points
    /// relative to the top left of the captured region; `scale` is pixels per point.
    private static func mark(_ image: CGImage, element: CGRect?, cursor: CGPoint, badge: Int, scale: CGFloat, contour: ComponentContour, stroke: [CGPoint]) -> CGImage? {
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

        if !stroke.isEmpty {
            context.saveGState()
            context.translateBy(x: 0, y: CGFloat(height))
            context.scaleBy(x: scale, y: -scale)
            let ink = PenStroke()
            stroke.forEach(ink.append)
            ink.draw(in: context)
            context.restoreGState()
        }

        var anchor = CGPoint(x: cursor.x * scale, y: CGFloat(height) - cursor.y * scale)
        if stroke.count > 1 { anchor = CGPoint(x: 15 * scale, y: CGFloat(height) - 15 * scale) }
        if let element {
            let box = toPixels(element)
            context.setStrokeColor(accent)
            context.setLineWidth(3 * scale)
            context.addPath(contour.path(in: box))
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
