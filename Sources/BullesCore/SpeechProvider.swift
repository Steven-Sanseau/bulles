import Foundation

public enum SpeechProvider: String, CaseIterable {
    case openai, mistral, grok, elevenlabs, gradium, assemblyai

    public var name: String {
        switch self {
        case .openai: return "OpenAI"
        case .mistral: return "Mistral"
        case .grok: return "Grok (xAI)"
        case .elevenlabs: return "ElevenLabs"
        case .gradium: return "Gradium"
        case .assemblyai: return "AssemblyAI"
        }
    }

    public var environmentKey: String {
        (self == .grok ? "XAI" : rawValue.uppercased()) + "_API_KEY"
    }

    public var defaultModel: String {
        switch self {
        case .openai: return "gpt-transcribe"
        case .mistral: return "voxtral-small-transcribe-3"
        case .elevenlabs: return "scribe_v3"
        case .grok: return "grok-voice-transcribe-2.0"
        default: return ""
        }
    }

    fileprivate var endpoint: URL? {
        let address: String
        switch self {
        case .openai: address = "https://api.openai.com/v1/audio/transcriptions"
        case .mistral: address = "https://api.mistral.ai/v1/audio/transcriptions"
        case .grok: address = "https://api.x.ai/v1/stt"
        case .elevenlabs: address = "https://api.elevenlabs.io/v1/speech-to-text"
        case .gradium: address = "https://api.gradium.ai/api/speech/asr"
        case .assemblyai: return nil
        }
        return URL(string: address)
    }
}

public struct SpeechTranscript {
    public let text: String
    public let words: [Word]
    public let language: String?
    public init(text: String, words: [Word], language: String?) {
        self.text = text
        self.words = words
        self.language = language
    }
}

private final class RejectRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}

/// Adapts one bounded audio interval to the provider's file transcription protocol.
public struct SpeechClient {
    public let provider: SpeechProvider
    let key: String
    let model: String
    let language: String?
    public init(provider: SpeechProvider, key: String, model: String, language: String?) {
        self.provider = provider
        self.key = key
        self.model = model.isEmpty ? provider.defaultModel : model
        self.language = language
    }

    func request(wav: Data) throws -> URLRequest {
        guard var url = provider.endpoint else { throw URLError(.unsupportedURL) }
        if provider == .gradium, let language {
            let config = try JSONEncoder().encode(["language": language])
            url.append(queryItems: [URLQueryItem(name: "json_config", value: String(decoding: config, as: UTF8.self))])
        }
        var request = URLRequest(url: url, timeoutInterval: 45)
        request.httpMethod = "POST"
        switch provider {
        case .gradium:
            request.setValue(key, forHTTPHeaderField: "x-api-key")
            request.setValue("audio/wav", forHTTPHeaderField: "Content-Type")
            request.httpBody = wav
            return request
        case .elevenlabs: request.setValue(key, forHTTPHeaderField: "xi-api-key")
        default: request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        }
        var fields = [(String, String)]()
        if !model.isEmpty { fields.append((provider == .elevenlabs ? "model_id" : "model", model)) }
        if let language {
            let field: String
            switch provider {
            case .elevenlabs: field = "language_code"
            case .openai where model == "gpt-transcribe": field = "languages[]"
            default: field = "language"
            }
            fields.append((field, language))
        }
        if provider == .mistral, model.hasPrefix("voxtral-mini-transcribe-3") {
            fields.append(("timestamp_granularities", "segment"))
        }
        let boundary = UUID().uuidString
        var body = Data()
        for (field, value) in fields {
            body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(field)\"\r\n\r\n\(value)\r\n".utf8))
        }
        body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"audio.wav\"\r\nContent-Type: audio/wav\r\n\r\n".utf8))
        body.append(wav)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        return request
    }

    static let transport = URLSession(configuration: .ephemeral, delegate: RejectRedirects(), delegateQueue: nil)

    public func transcribe(pcm: Data, offsetMs: Int) async throws -> [Word] {
        var wav = Data("RIFF".utf8)
        func little<T: FixedWidthInteger>(_ number: T) -> Data {
            withUnsafeBytes(of: number.littleEndian) { Data($0) }
        }
        wav.append(little(UInt32(pcm.count + 36)))
        wav.append(Data("WAVEfmt ".utf8))
        wav.append(little(UInt32(16)))
        wav.append(little(UInt16(1)))
        wav.append(little(UInt16(1)))
        wav.append(little(UInt32(16000)))
        wav.append(little(UInt32(32000)))
        wav.append(little(UInt16(2)))
        wav.append(little(UInt16(16)))
        wav.append(Data("data".utf8))
        wav.append(little(UInt32(pcm.count)))
        wav.append(pcm)
        let (data, response) = try await Self.transport.data(for: request(wav: wav))
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            throw NSError(domain: "Bulles.STT", code: status, userInfo: [NSLocalizedDescriptionKey: "\(provider.name) · HTTP \(status). Vérifie le modèle, la clé et le quota."])
        }
        return try decode(data, offset: offsetMs, duration: pcm.count / 32)
    }

    func decode(_ data: Data, offset: Int, duration: Int) throws -> [Word] {
        func interval(_ text: String, _ start: Double?, _ end: Double?) -> Word {
            func ms(_ seconds: Double?, fallback: Int) -> Int {
                guard let seconds, seconds.isFinite else { return fallback }
                return Int(min(Double(duration), max(0, seconds * 1000)).rounded())
            }
            let begin = ms(start, fallback: 0)
            return Word(text: text, start: offset + begin, end: offset + max(begin, ms(end, fallback: duration)))
        }
        if provider == .gradium {
            struct Event: Decodable { let type: String; let text: String?; let start_s: Double?; let stop_s: Double? }
            var result: [Word] = []
            for line in data.split(separator: 10) {
                let event = try JSONDecoder().decode(Event.self, from: line)
                if event.type == "error" { throw URLError(.cannotParseResponse) }
                if event.type == "text", let text = event.text {
                    result.append(interval(text, event.start_s, event.stop_s ?? event.start_s))
                } else if event.type == "end_text", let last = result.popLast() {
                    result.append(interval(last.text, Double(last.start - offset) / 1000, event.stop_s))
                }
            }
            return result
        }
        struct Token: Decodable { let text: String; let start: Double; let end: Double; let type: String? }
        struct Reply: Decodable { let text: String; let words: [Token]?; let segments: [Token]? }
        let reply = try JSONDecoder().decode(Reply.self, from: data)
        let tokens = (reply.words ?? reply.segments ?? []).filter { $0.type != "spacing" }
        if !tokens.isEmpty { return tokens.map { interval($0.text, $0.start, $0.end) } }
        // A text-only response is timed to its actual audio interval.
        return reply.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? [] : [interval(reply.text, nil, nil)]
    }
}
