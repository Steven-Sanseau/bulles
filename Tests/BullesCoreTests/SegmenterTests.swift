import CoreGraphics
import XCTest
@testable import BullesCore

final class SegmenterTests: XCTestCase {
    /// Builds words from "text@start" items, each lasting 300 ms.
    private func words(_ items: String...) -> [Word] {
        items.map { item in
            let parts = item.split(separator: "@")
            let start = Int(parts[1])!
            return Word(text: String(parts[0]), start: start, end: start + 300)
        }
    }

    private func texts(_ words: [Word], _ clicks: [Int]) -> ([String], String) {
        let result = Segmenter.split(words: words, clicksMs: clicks)
        return (result.bubbles.map(Segmenter.text), Segmenter.text(result.rest))
    }

    func testTalkThenClickPutsWhatWasSaidInTheBubble() {
        let w = words("Ce@0", "bouton@350", "est@700", "petit.@1050", "Ce@4000", "titre@4350", "flou.@4700", "Voilà.@8000")
        let (bubbles, rest) = texts(w, [2500, 6000])
        XCTAssertEqual(bubbles, ["Ce bouton est petit.", "Ce titre flou."])
        XCTAssertEqual(rest, "Voilà.")
    }

    func testClickInTheMiddleOfASentenceTakesTheWholeSentence() {
        let w = words("Ce@0", "bouton@350", "est@700", "trop@1050", "petit.@1400", "Autre@3000", "chose.@3350")
        let (bubbles, rest) = texts(w, [500])
        XCTAssertEqual(bubbles, ["Ce bouton est trop petit."])
        XCTAssertEqual(rest, "Autre chose.")
    }

    func testClickThenTalkPutsWhatFollowsInTheBubble() {
        let w = words("Ce@500", "bouton@850", "moche.@1200", "Ce@3500", "lien@3850", "aussi.@4200")
        let (bubbles, rest) = texts(w, [100, 3000])
        XCTAssertEqual(bubbles, ["Ce bouton moche.", "Ce lien aussi."])
        XCTAssertEqual(rest, "")
    }

    func testClickThenTalkLeavesTheSentenceInProgressToTheNextClick() {
        let w = words("Top.@500", "Ce@2400", "lien@2750", "est@3100", "moche.@3450")
        let (bubbles, rest) = texts(w, [100, 3000])
        XCTAssertEqual(bubbles, ["Top.", "Ce lien est moche."])
        XCTAssertEqual(rest, "")
    }

    func testALongSentenceStopsFillingTheBubbleAfterTheWindow() {
        let w = (0..<30).map { Word(text: "mot\($0)", start: $0 * 350, end: $0 * 350 + 300) }
        let result = Segmenter.split(words: w, clicksMs: [1000])
        XCTAssertEqual(result.bubbles[0].count, 15)
        XCTAssertEqual(result.rest.count, 15)
    }

    func testDuringALiveSessionTheWordsHeardSoFarAreAlreadyInTheBubble() {
        let w = words("Ce@0", "bouton@350")
        let (bubbles, rest) = texts(w, [500])
        XCTAssertEqual(bubbles, ["Ce bouton"])
        XCTAssertEqual(rest, "")
    }

    func testNoClicksLeavesEverythingUnattached() {
        let w = words("Juste@0", "du@350", "texte.@700")
        let (bubbles, rest) = texts(w, [])
        XCTAssertEqual(bubbles, [])
        XCTAssertEqual(rest, "Juste du texte.")
    }

    func testNoWords() {
        let (bubbles, rest) = texts([], [1000, 2000])
        XCTAssertEqual(bubbles, ["", ""])
        XCTAssertEqual(rest, "")
    }
}

final class FramingTests: XCTestCase {
    private let display = CGRect(x: 0, y: 0, width: 1600, height: 1000)

    func testZoomsAroundTheCursor() {
        let r = Framing.region(cursor: CGPoint(x: 800, y: 500), element: nil, display: display, zoom: 2)
        XCTAssertEqual(r, CGRect(x: 400, y: 250, width: 800, height: 500))
    }

    func testStaysInsideTheDisplayNearACorner() {
        let r = Framing.region(cursor: CGPoint(x: 10, y: 990), element: nil, display: display, zoom: 2)
        XCTAssertEqual(r, CGRect(x: 0, y: 500, width: 800, height: 500))
    }

    func testKeepsASmallElementFullyInView() {
        let element = CGRect(x: 100, y: 100, width: 300, height: 60)
        let r = Framing.region(cursor: CGPoint(x: 390, y: 150), element: element, display: display, zoom: 2)
        XCTAssertTrue(r.contains(element))
        XCTAssertEqual(r.size, CGSize(width: 800, height: 500))
    }

    func testZoomsOutForAnElementLargerThanTheZoomedView() {
        let element = CGRect(x: 100, y: 100, width: 1200, height: 300)
        let r = Framing.region(cursor: CGPoint(x: 200, y: 200), element: element, display: display, zoom: 2)
        XCTAssertTrue(r.contains(element))
        XCTAssertEqual(r.width / r.height, 1.6, accuracy: 0.01)
    }

    func testAnElementBiggerThanTheDisplayGivesTheWholeDisplay() {
        let element = CGRect(x: -50, y: -50, width: 3000, height: 3000)
        let r = Framing.region(cursor: CGPoint(x: 200, y: 200), element: element, display: display, zoom: 2)
        XCTAssertEqual(r, display)
    }

    func testWorksOnASecondDisplayWithAnOffsetOrigin() {
        let second = CGRect(x: 1600, y: -200, width: 1920, height: 1080)
        let r = Framing.region(cursor: CGPoint(x: 1700, y: -150), element: nil, display: second, zoom: 2)
        XCTAssertEqual(r, CGRect(x: 1600, y: -200, width: 960, height: 540))
    }
}

final class SpectrumTests: XCTestCase {
    private func sine(_ frequency: Double, amplitude: Float, rate: Double = 48_000) -> [Float] {
        (0..<1024).map { amplitude * Float(sin(2 * Double.pi * frequency * Double($0) / rate)) }
    }

    /// The band that holds a frequency, with the same spacing as `Spectrum`.
    private func band(of frequency: Double, count: Int) -> Int {
        Int(log(frequency / 100) / log(60) * Double(count))
    }

    func testSilenceGivesNoBars() {
        let spectrum = Spectrum(bandCount: 24)
        let silence = [Float](repeating: 0, count: 1024)
        XCTAssertEqual(spectrum.bands(silence, count: 1024, sampleRate: 48_000), [Float](repeating: 0, count: 24))
    }

    func testALoudToneLightsItsOwnBandOnly() {
        let spectrum = Spectrum(bandCount: 24)
        let tone = sine(1000, amplitude: 1)
        let bands = spectrum.bands(tone, count: 1024, sampleRate: 48_000)
        let own = band(of: 1000, count: 24)
        XCTAssertEqual(bands[own], 1)
        XCTAssertLessThan(bands[0], 0.1)
        XCTAssertLessThan(bands[23], 0.1)
    }

    func testAQuietToneGivesASmallerBar() {
        let spectrum = Spectrum(bandCount: 24)
        let own = band(of: 1000, count: 24)
        let quiet = spectrum.bands(sine(1000, amplitude: 0.01), count: 1024, sampleRate: 48_000)[own]
        XCTAssertGreaterThan(quiet, 0.3)
        XCTAssertLessThan(quiet, 0.8)
    }

    func testShortBuffersAreAccepted() {
        let spectrum = Spectrum(bandCount: 24)
        let tone = sine(1000, amplitude: 1)
        XCTAssertEqual(spectrum.bands(tone, count: 300, sampleRate: 48_000).count, 24)
    }
}

final class MarkdownExporterTests: XCTestCase {
    private let session = Session(startedAt: Date(timeIntervalSince1970: 0), durationMs: 5000,
                                  annotations: [Annotation(index: 1, timeMs: 1000, screenshot: "01.png", text: "Trop petit.")],
                                  rest: "Fin.")

    func testTheClipboardTextPointsToTheImagesByAbsolutePath() {
        let text = MarkdownExporter.render(session, folder: URL(fileURLWithPath: "/tmp/session"))
        XCTAssertTrue(text.contains("![Annotation 1](</tmp/session/01.png>)"))
        XCTAssertTrue(text.contains("Trop petit."))
        XCTAssertTrue(text.contains("## Sans élément\n\nFin."))
    }

    func testTheFileThatTravelsWithItsImagesNamesThemByFileName() {
        let text = MarkdownExporter.render(session, folder: nil)
        XCTAssertTrue(text.contains("![Annotation 1](01.png)"))
        XCTAssertFalse(text.contains("/tmp"))
        XCTAssertFalse(text.contains("Annotations vocales"))
    }

    func testVoiceOnlySessionHasNoHeaderOrLeadingBlankLine() {
        let voiceOnly = Session(startedAt: Date(timeIntervalSince1970: 0), durationMs: 5000,
                                annotations: [], rest: "Bonjour le monde.")
        XCTAssertEqual(MarkdownExporter.render(voiceOnly, folder: nil), "Bonjour le monde.\n")
        XCTAssertEqual(HTMLExporter.render(voiceOnly), "<meta charset=\"utf-8\"><p>Bonjour le monde.</p>")
    }
}

final class SessionFormatTests: XCTestCase {
    private func decode(_ json: String) throws -> Session {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(Session.self, from: Data(json.utf8))
    }

    func testASessionSavedByTheFirstVersionIsStillReadable() throws {
        let session = try decode(#"{"startedAt":"2026-11-26T09:49:21Z","durationMs":69000,"intro":"Du texte.","annotations":[]}"#)
        XCTAssertEqual(session.rest, "Du texte.")
        XCTAssertEqual(session.preview, "Du texte.")
    }

    func testASessionSurvivesBeingSavedAndReadBack() throws {
        var session = Session(startedAt: Date(timeIntervalSince1970: 1_800_000_000), durationMs: 23000,
                              annotations: [Annotation(index: 1, timeMs: 500, screenshot: "01.png", text: "Trop petit.")],
                              rest: "Fin.")
        session.language = "fr"
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let json = String(data: try encoder.encode(session), encoding: .utf8)!
        XCTAssertFalse(json.contains("intro"))
        let back = try decode(json)
        XCTAssertEqual(back.rest, "Fin.")
        XCTAssertEqual(back.annotations.first?.screenshot, "01.png")
        XCTAssertEqual(back.preview, "Trop petit.")
    }

    func testTitlesUseAShortSelector() {
        let element = ElementInfo(app: "Helium", role: "AXGroup", domClasses: ["relative", "flex", "min-w-0", "flex-1"])
        XCTAssertEqual(MarkdownExporter.heading(element), "Bloc `.relative.flex…` — Helium")
        XCTAssertEqual(element.selector, ".relative.flex.min-w-0.flex-1")
    }
}

final class HTMLExporterTests: XCTestCase {
    func testTheFormattedTextHasTitlesTextAndTheElementDetails() {
        let element = ElementInfo(app: "Helium", role: "AXButton", name: "Envoyer <vite>", domClasses: ["btn", "primary", "lg"],
                                  url: "https://exemple.fr/a?b=1&c=2")
        let session = Session(startedAt: Date(timeIntervalSince1970: 0), durationMs: 5000,
                              annotations: [Annotation(index: 1, timeMs: 1000, element: element, screenshot: "01.png", text: "Trop petit.")],
                              rest: "Fin.")
        let html = HTMLExporter.render(session)
        XCTAssertTrue(html.contains("<h2>1 · Bouton « Envoyer &lt;vite&gt; » — Helium (0:01)</h2>"))
        XCTAssertTrue(html.contains("<p>Trop petit.</p>"))
        XCTAssertTrue(html.contains("<code>.btn.primary.lg</code>"))
        XCTAssertTrue(html.contains("<a href=\"https://exemple.fr/a?b=1&amp;c=2\">"))
        XCTAssertTrue(html.contains("<li>Capture : 01.png</li>"))
        XCTAssertTrue(html.contains("<h2>Sans élément</h2><p>Fin.</p>"))
    }

    func testASelectorInATitleBecomesCode() {
        XCTAssertEqual(HTMLExporter.code("Bloc `.a.b…` — App"), "Bloc <code>.a.b…</code> — App")
        XCTAssertEqual(HTMLExporter.code("Un ` seul"), "Un ` seul")
    }
}

final class TailTests: XCTestCase {
    func testAShortTextIsKeptWhole() {
        XCTAssertEqual(Segmenter.tail("Ce bouton est petit.", limit: 40), "Ce bouton est petit.")
    }

    func testALongTextKeepsItsLastWholeWords() {
        XCTAssertEqual(Segmenter.tail("Ce bouton est beaucoup trop petit", limit: 12), "…trop petit")
    }

    func testOneVeryLongWordIsCutAnyway() {
        XCTAssertEqual(Segmenter.tail("anticonstitutionnellement", limit: 6), "…lement")
    }
}

final class AudioRetentionTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func expired(_ retention: AudioRetention, hoursAgo: Double) -> Bool {
        retention.isExpired(endedAt: now.addingTimeInterval(-hoursAgo * 3600), now: now)
    }

    func testEachRuleKeepsTheAudioForItsOwnTime() {
        XCTAssertTrue(expired(.none, hoursAgo: 0))
        XCTAssertFalse(expired(.day, hoursAgo: 23))
        XCTAssertTrue(expired(.day, hoursAgo: 25))
        XCTAssertFalse(expired(.week, hoursAgo: 6 * 24))
        XCTAssertTrue(expired(.week, hoursAgo: 8 * 24))
        XCTAssertFalse(expired(.always, hoursAgo: 10_000))
    }

    func testAnUnknownSavedValueFallsBackToOneDay() {
        XCTAssertNil(AudioRetention(rawValue: "forever"))
        XCTAssertEqual(AudioRetention.fallback, .day)
    }
}
