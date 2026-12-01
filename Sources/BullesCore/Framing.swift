import CoreGraphics
import Foundation

/// Chooses the part of the display to capture for an annotation: a zoomed view centred
/// on the cursor, with the annotated element kept fully in view when it fits.
public enum Framing {
    public static func region(cursor: CGPoint, element: CGRect?, display: CGRect,
                              zoom: CGFloat, margin: CGFloat = 24) -> CGRect {
        let zoom = max(zoom, 1)
        var width = display.width / zoom
        var height = display.height / zoom
        var center = cursor

        if let element {
            let visible = element.intersection(display)
            if !visible.isNull, visible.width > 0, visible.height > 0 {
                let neededWidth = visible.width + 2 * margin
                let neededHeight = visible.height + 2 * margin
                if neededWidth > width || neededHeight > height {
                    // Zoom out, keeping the display's proportions, until the element fits.
                    let grow = min(max(neededWidth / width, neededHeight / height), zoom)
                    width *= grow
                    height *= grow
                    center = CGPoint(x: visible.midX, y: visible.midY)
                } else {
                    center.x = min(max(center.x, visible.maxX + margin - width / 2), visible.minX - margin + width / 2)
                    center.y = min(max(center.y, visible.maxY + margin - height / 2), visible.minY - margin + height / 2)
                }
            }
        }

        var region = CGRect(x: center.x - width / 2, y: center.y - height / 2, width: width, height: height)
        region.origin.x = min(max(region.minX, display.minX), display.maxX - width)
        region.origin.y = min(max(region.minY, display.minY), display.maxY - height)
        return region.integral.intersection(display)
    }
}
