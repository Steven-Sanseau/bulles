import ImageIO
import Foundation
import XCTest
@testable import BullesCore

final class JevTests: XCTestCase {
    private final class Fixture: URLProtocol {
        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func startLoading() {
            XCTAssertEqual(request.url?.absoluteString, "https://api.typesafe.ai/v1/systemone")
            XCTAssertEqual(request.value(forHTTPHeaderField: "TypeSafe-Danger-Zone-Images"), "true")
            var body = request.httpBody ?? Data()
            if body.isEmpty, let stream = request.httpBodyStream {
                stream.open()
                defer { stream.close() }
                var buffer = [UInt8](repeating: 0, count: 4096)
                while true {
                    let count = stream.read(&buffer, maxLength: buffer.count)
                    if count <= 0 { break }
                    body.append(contentsOf: buffer.prefix(count))
                }
            }
            let payload = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
            let assets = payload?["assets"] as? [String: [String: String]]
            XCTAssertEqual(assets?.count, 2)
            for asset in assets?.values ?? [:].values {
                guard let encoded = asset["data_base64"], let bytes = Data(base64Encoded: encoded),
                      let source = CGImageSourceCreateWithData(bytes as CFData, nil),
                      let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
                    XCTFail("Missing JPEG"); return
                }
                XCTAssertEqual(image.width, 280)
                XCTAssertEqual(image.height, 280)
            }
            XCTAssertEqual((payload?["state"] as? [String: String])?["remark"], "Où est le stylo ?")
            let answer = #"{"answers":{"target":{"choice":"capture_2","confidence":0.98},"intent":{"choice":"question","confidence":0.99}}}"#
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(answer.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
        override func stopLoading() {}
    }

    func testReviewChangesOnlyThePromptReference() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        let pixel = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jWZkAAAAASUVORK5CYII=")!
        for name in ["01.png", "02.png"] { try pixel.write(to: dir.appendingPathComponent(name)) }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [Fixture.self]
        let annotations = [Annotation(index: 1, timeMs: 10, screenshot: "01.png", text: "Où est le stylo ?"),
                           Annotation(index: 2, timeMs: 20, screenshot: "02.png")]
        let reviewed = try await Jev.review(annotations, in: dir, key: "fixture", session: URLSession(configuration: config))
        XCTAssertEqual(reviewed[0].screenshot, "01.png")
        XCTAssertEqual(reviewed[0].visualReview?.targetIndex, 2)
        var recording = Session(startedAt: Date(), durationMs: 100, annotations: reviewed)
        XCTAssertTrue(ClipboardExporter.render(recording).text.contains("Question · 02.png — Où est le stylo ?"))
        recording.annotations[0].visualReview = VisualReview(intent: "Question", targetIndex: nil)
        XCTAssertTrue(ClipboardExporter.render(recording).text.contains("Question · Capture incertaine — Où est le stylo ?"))
    }
}
