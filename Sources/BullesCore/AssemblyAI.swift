import Foundation

/// Pre-recorded transcription with AssemblyAI: upload the file, submit a job, poll for the result.
public struct AssemblyAI {
    public struct Transcript {
        public let text: String
        public let words: [Word]
        public let language: String?
    }

    public enum Failure: LocalizedError {
        case http(Int, String)
        case api(String)
        case timeout

        public var errorDescription: String? {
            switch self {
            case .http(let code, let body): return "AssemblyAI a répondu \(code) : \(body.prefix(200))"
            case .api(let message): return "AssemblyAI : \(message)"
            case .timeout: return "AssemblyAI : la transcription n'a pas abouti dans le délai."
            }
        }
    }

    private struct Upload: Decodable { let upload_url: String }
    private struct Job: Decodable {
        struct W: Decodable { let text: String; let start: Int; let end: Int }
        let id: String
        let status: String
        let error: String?
        let text: String?
        let words: [W]?
        let language_code: String?
    }

    private let key: String
    private let base: URL
    private let session: URLSession

    public init(key: String, base: URL = URL(string: "https://api.assemblyai.com")!, session: URLSession = .shared) {
        self.key = key
        self.base = base
        self.session = session
    }

    /// - Parameter language: a code such as "fr", or nil to let the service detect it.
    public func transcribe(file: URL, language: String?, timeout: TimeInterval = 600) async throws -> Transcript {
        var upload = request("/v2/upload", method: "POST")
        upload.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        let (uploadData, uploadResponse) = try await session.upload(for: upload, fromFile: file)
        try check(uploadData, uploadResponse)
        let audioURL = try JSONDecoder().decode(Upload.self, from: uploadData).upload_url

        var body: [String: Any] = ["audio_url": audioURL]
        if let language {
            body["language_code"] = language
        } else {
            body["language_detection"] = true
        }
        var submit = request("/v2/transcript", method: "POST")
        submit.setValue("application/json", forHTTPHeaderField: "Content-Type")
        submit.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (submitData, submitResponse) = try await session.data(for: submit)
        try check(submitData, submitResponse)
        var job = try JSONDecoder().decode(Job.self, from: submitData)

        let deadline = Date().addingTimeInterval(timeout)
        while job.status == "queued" || job.status == "processing" {
            guard Date() < deadline else { throw Failure.timeout }
            try await Task.sleep(nanoseconds: 1_500_000_000)
            let (data, response) = try await session.data(for: request("/v2/transcript/\(job.id)", method: "GET"))
            if (response as? HTTPURLResponse)?.statusCode == 429 {
                try await Task.sleep(nanoseconds: 3_000_000_000)
                continue
            }
            try check(data, response)
            job = try JSONDecoder().decode(Job.self, from: data)
        }
        guard job.status == "completed" else {
            throw Failure.api(job.error ?? "statut \(job.status)")
        }
        let words = (job.words ?? []).map { Word(text: $0.text, start: $0.start, end: $0.end) }
        return Transcript(text: job.text ?? "", words: words, language: job.language_code)
    }

    private func request(_ path: String, method: String) -> URLRequest {
        var request = URLRequest(url: base.appendingPathComponent(path))
        request.httpMethod = method
        request.setValue(key, forHTTPHeaderField: "Authorization")
        return request
    }

    private func check(_ data: Data, _ response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse else { return }
        guard (200..<300).contains(http.statusCode) else {
            throw Failure.http(http.statusCode, String(data: data, encoding: .utf8) ?? "")
        }
    }
}
