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
        XCTAssertEqual(export.text, "[01.png]\nOù est\n le <stylo> ?\n\nGarde la barre transparente.")
        XCTAssertTrue(export.html.contains("Où est<br> le &lt;stylo&gt; ?"))
        for noise in ["AXGroup", "debug-class", "0:03", "file://"] {
            XCTAssertFalse(export.text.contains(noise))
            XCTAssertFalse(export.html.contains(noise))
        }
    }

    func testSilentCaptureAndMultipleRemarks() {
        let notes = [Annotation(index: 1, timeMs: 0, screenshot: "01.png"),
                     Annotation(index: 2, timeMs: 100, screenshot: "02.png")]
        var session = Session(startedAt: Date(), durationMs: 200, annotations: notes)
        XCTAssertEqual(ClipboardExporter.render(session).text, "")
        XCTAssertEqual(ClipboardExporter.render(session).html, "")
        session.annotations[0].text = "Déplace le bouton."
        session.annotations[1].text = "Garde cette couleur."
        XCTAssertEqual(ClipboardExporter.render(session).text, "[01.png]\nDéplace le bouton.\n\n[02.png]\nGarde cette couleur.")
    }

    func testSpeechOnlyAndFailedSessions() {
        var session = Session(startedAt: Date(), durationMs: 0, annotations: [], rest: "Pourquoi ?")
        XCTAssertFalse(ClipboardExporter.render(session).text.contains("capture"))
        XCTAssertTrue(ClipboardExporter.render(session).text.hasSuffix("Pourquoi ?"))
        session.rest = ""
        session.transcriptionError = "provider details"
        XCTAssertEqual(ClipboardExporter.render(session).text, "")
    }
}
