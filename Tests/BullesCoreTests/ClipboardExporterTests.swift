import XCTest
@testable import BullesCore

final class ClipboardExporterTests: XCTestCase {
    func testPromptPairsSpeechWithItsScreenshotAndOmitsDiagnostics() {
        let element = ElementInfo(app: "Bulles", role: "AXGroup", domClasses: ["debug-class"])
        let session = Session(startedAt: Date(), durationMs: 13000, annotations: [
            Annotation(index: 1, timeMs: 3000, element: element, screenshot: "01.png", text: "Où est\n le <stylo> ?"),
            Annotation(index: 2, timeMs: 12000, screenshot: "02.png")
        ], rest: "Garde la barre transparente.")
        let export = ClipboardExporter.render(session)
        XCTAssertTrue(export.text.contains("- 01.png · Bulles — Où est le <stylo> ?\n- 02.png\n\nGarde la barre transparente."))
        XCTAssertTrue(export.html.contains("Où est le &lt;stylo&gt; ?"))
        for noise in ["AXGroup", "debug-class", "0:03", "file://"] {
            XCTAssertFalse(export.text.contains(noise))
            XCTAssertFalse(export.html.contains(noise))
        }
    }

    func testSpeechOnlyAndFailedSessions() {
        var session = Session(startedAt: Date(), durationMs: 0, annotations: [], rest: "Pourquoi ?")
        XCTAssertFalse(ClipboardExporter.render(session).text.contains("capture"))
        XCTAssertTrue(ClipboardExporter.render(session).text.hasSuffix("Pourquoi ?"))
        session.rest = ""
        session.transcriptionError = "provider details"
        XCTAssertEqual(ClipboardExporter.render(session).text, "Transcription indisponible.")
    }
}
