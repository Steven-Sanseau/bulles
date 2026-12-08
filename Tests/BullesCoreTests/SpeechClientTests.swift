import XCTest
@testable import BullesCore

final class SpeechClientTests: XCTestCase {
    func testProviderWireFormats() throws {
        let cases: [(SpeechProvider, String, String, String, String?)] = [
            (.openai, "api.openai.com/v1/audio/transcriptions", "Authorization", "Bearer fixture", "model"),
            (.mistral, "api.mistral.ai/v1/audio/transcriptions", "Authorization", "Bearer fixture", "model"),
            (.grok, "api.x.ai/v1/stt", "Authorization", "Bearer fixture", "model"),
            (.elevenlabs, "api.elevenlabs.io/v1/speech-to-text", "xi-api-key", "fixture", "model_id"),
            (.gradium, "api.gradium.ai/api/speech/asr", "x-api-key", "fixture", nil)
        ]
        for (provider, endpoint, header, credential, field) in cases {
            let client = SpeechClient(provider: provider, key: "fixture", model: "", language: "fr")
            let audio = Data("audio-fixture".utf8)
            let req = try client.request(wav: audio)
            let url = try XCTUnwrap(req.url)
            XCTAssertEqual(url.scheme, "https")
            XCTAssertEqual((url.host ?? "") + url.path, endpoint)
            XCTAssertEqual(req.value(forHTTPHeaderField: header), credential)
            XCTAssertEqual(req.httpMethod, "POST")
            if let field {
                let body = String(decoding: try XCTUnwrap(req.httpBody), as: UTF8.self)
                XCTAssertTrue(body.contains("name=\"\(field)\"\r\n\r\n\(provider.defaultModel)"))
                let languageField = [SpeechProvider.elevenlabs: "language_code", .openai: "languages[]"][provider] ?? "language"
                XCTAssertTrue(body.contains("name=\"\(languageField)\""))
                XCTAssertTrue(body.components(separatedBy: "name=\"file\"").last?.contains("audio-fixture") == true)
            } else {
                XCTAssertEqual(req.httpBody, audio)
                let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first
                XCTAssertEqual(query?.value, #"{"language":"fr"}"#)
            }
        }
    }

    func testResponseIntervalsOnSessionTimeline() throws {
        let expected = Word(text: "Bonjour", start: 4250, end: 4500)
        for (provider, json) in [
            (SpeechProvider.grok, #"{"text":"Bonjour","words":[{"text":"Bonjour","start":0.25,"end":0.5}]}"#),
            (.elevenlabs, #"{"text":"Bonjour","words":[{"text":" ","type":"spacing","start":0,"end":0.25},{"text":"Bonjour","type":"word","start":0.25,"end":0.5}]}"#),
            (.mistral, #"{"text":"Bonjour","segments":[{"text":"Bonjour","start":0.25,"end":0.5}]}"#),
            (.gradium, #"{"type":"text","text":"Bonjour","start_s":0.25}"# + "\n" + #"{"type":"end_text","stop_s":0.5}"#)
        ] {
            let client = SpeechClient(provider: provider, key: "", model: "", language: nil)
            XCTAssertEqual(try client.decode(Data(json.utf8), offset: 4000, duration: 1000), [expected])
        }
        let client = SpeechClient(provider: .openai, key: "", model: "", language: nil)
        XCTAssertEqual(try client.decode(Data(#"{"text":"Bonjour"}"#.utf8), offset: 4000, duration: 1000),
                       [Word(text: "Bonjour", start: 4000, end: 5000)])
        XCTAssertThrowsError(try client.decode(Data("{}".utf8), offset: 0, duration: 100))
    }

    func testGradiumMidStreamErrorTriggersRecovery() {
        let client = SpeechClient(provider: .gradium, key: "", model: "", language: nil)
        XCTAssertThrowsError(try client.decode(Data(#"{"type":"error","message":"fixture"}"#.utf8), offset: 0, duration: 100))
    }
}
