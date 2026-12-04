import AppKit
import XCTest
@testable import Bulles

final class ClipboardTests: XCTestCase {
    @MainActor func testMixedSessionContainsTranscriptAndEmbeddedImageInOneItem() throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: url) }
        let png = try XCTUnwrap(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/qKsAAAAASUVORK5CYII="))
        try png.write(to: url)
        XCTAssertTrue(Pipeline.copySession(.init(text: "Un <exemple>", html: nil, images: [url]), to: board))
        XCTAssertEqual(board.pasteboardItems?.count, 1)
        XCTAssertEqual(board.string(forType: .string), "Un <exemple>")
        XCTAssertTrue(board.string(forType: .html)?.contains(png.base64EncodedString()) == true)
        let rtfd = try XCTUnwrap(board.data(forType: .rtfd))
        let rich = try XCTUnwrap(NSAttributedString(rtfd: rtfd, documentAttributes: nil))
        let attachment = try XCTUnwrap(rich.attribute(.attachment, at: rich.length - 1, effectiveRange: nil) as? NSTextAttachment)
        XCTAssertEqual(attachment.fileWrapper?.regularFileContents, png)
    }
}
