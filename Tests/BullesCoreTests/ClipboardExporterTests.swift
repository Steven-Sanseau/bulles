import XCTest
@testable import BullesCore

final class ClipboardExporterTests: XCTestCase {
    func testCompactReferencesAndSpeechInBothFormats() {
        let session = Session(startedAt: Date(), durationMs: 13000, annotations: [
            Annotation(index: 1, timeMs: 3000, screenshot: "01.png", text: "Afficher <Stylo>."),
            Annotation(index: 2, timeMs: 12000, text: "Puis arrêter.")
        ], rest: "Dernière phrase.")
        let export = ClipboardExporter.render(session, movie: nil)
        XCTAssertEqual(export.text, "0:03 · 01.png — Afficher <Stylo>.\n0:12 — Puis arrêter.\nDernière phrase.")
        XCTAssertTrue(export.html.contains("Afficher &lt;Stylo&gt;."))
        XCTAssertEqual(export.html.components(separatedBy: "01.png").count, 2)
    }
}
