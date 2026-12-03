import AppKit

/// Accessibility paths use AppKit's unflipped coordinate system. Store the
/// outline in unit coordinates so the overlay and the Retina export agree.
struct ComponentContour {
    var unitPath: CGPath?
    init(_ path: CGPath? = nil) {
        guard let path else { return }
        let box = path.boundingBoxOfPath
        guard box.width > 0, box.height > 0 else { return }
        var normalize = CGAffineTransform(a: 1 / box.width, b: 0, c: 0, d: 1 / box.height,
                                          tx: -box.minX / box.width, ty: -box.minY / box.height)
        unitPath = path.copy(using: &normalize)
    }
    func path(in frame: CGRect) -> CGPath {
        var transform = CGAffineTransform(a: frame.width, b: 0, c: 0, d: frame.height,
                                          tx: frame.minX, ty: frame.minY)
        return unitPath?.copy(using: &transform) ?? CGPath(rect: frame, transform: nil)
    }
}
