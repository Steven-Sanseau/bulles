import XCTest
import CoreVideo
import ImageIO
@testable import Bulles

final class AnnotationFrameTests: XCTestCase {
    func testAnnotationFromRecordingOnOffsetDisplayWithoutScreenAccess() async throws {
        var buffer: CVPixelBuffer?
        XCTAssertEqual(CVPixelBufferCreate(nil, 400, 200, kCVPixelFormatType_32BGRA,
                                          [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer), kCVReturnSuccess)
        let frame = SpecMovie.Frame(pixels: try XCTUnwrap(buffer), bounds: CGRect(x: -200, y: 20, width: 200, height: 100))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: url) }
        try await Capture.shot(cursor: CGPoint(x: -80, y: 70), element: nil, badge: 1, zoom: 2,
                               frame: frame, hideOwnWindows: true, overlayWindows: [], to: url)
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        XCTAssertEqual(image.width, 200)
        XCTAssertEqual(image.height, 100)
        do {
            try await Capture.shot(cursor: CGPoint(x: 500, y: 70), element: nil, badge: 2, zoom: 2,
                                   frame: frame, hideOwnWindows: true, overlayWindows: [], to: url)
            XCTFail("Cursor outside the shared display")
        } catch Capture.Failure.outsideRecording {}
    }
}
