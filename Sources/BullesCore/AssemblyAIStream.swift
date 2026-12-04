import Foundation

/// Live transcription over AssemblyAI's streaming WebSocket.
///
/// Audio is 16 kHz mono 16-bit PCM in chunks of 50 to 1000 ms. Audio sent before the
/// connection is open is kept and sent first, so word times count from the first sample
/// of the recording, like the audio file's own timeline.
public final class AssemblyAIStream: NSObject, URLSessionWebSocketDelegate {
    public enum State: Equatable {
        case connecting
        case live
        case failed(String)
        case finished
    }

    /// All the words heard so far, in order. Called on the main queue; the last turn can still change.
    public var onWords: (([Word]) -> Void)?
    /// Called on the main queue.
    public var onState: ((State) -> Void)?
    /// Every server message as received, for debugging.
    public var onRaw: ((String) -> Void)?

    private let request: URLRequest
    private let queue = DispatchQueue(label: "app.bulles.assemblyai-stream")
    private var session: URLSession?
    private var task: URLSessionWebSocketTask?
    private var state = State.connecting
    private var isOpen = false
    private var backlog: [Data] = []
    private var turns: [Int: [Word]] = [:]
    private var waiters: [CheckedContinuation<Void, Never>] = []

    /// - Parameter language: a code such as "fr", or nil to let the model follow the speaker.
    public init(key: String, model: String = "assemblyai-stt-3-7-realtime", language: String?,
                endpoint: URL = URL(string: "wss://streaming.assemblyai.com/v3/ws")!) {
        var components = URLComponents(url: endpoint, resolvingAgainstBaseURL: false)!
        var items = [
            URLQueryItem(name: "speech_model", value: model),
            URLQueryItem(name: "sample_rate", value: "16000"),
            URLQueryItem(name: "encoding", value: "pcm_s16le"),
        ]
        if let language { items.append(URLQueryItem(name: "language_codes", value: "[\"\(language)\"]")) }
        components.queryItems = items
        var request = URLRequest(url: components.url!)
        request.setValue(key, forHTTPHeaderField: "Authorization")
        self.request = request
    }

    public func start() {
        queue.async {
            let delegateQueue = OperationQueue()
            delegateQueue.underlyingQueue = self.queue
            let session = URLSession(configuration: .ephemeral, delegate: self, delegateQueue: delegateQueue)
            let task = session.webSocketTask(with: self.request)
            self.session = session
            self.task = task
            task.resume()
            self.receive()
        }
    }

    public func send(_ pcm: Data) {
        queue.async {
            guard self.state == .connecting || self.state == .live else { return }
            if self.isOpen {
                self.task?.send(.data(pcm)) { _ in }
            } else {
                self.backlog.append(pcm)
            }
        }
    }

    /// Ends the session and waits for the last words.
    /// - Returns: the final words, or nil when the stream did not end cleanly.
    public func finish(timeout: TimeInterval = 8) async -> [Word]? {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            queue.async {
                guard self.state == .connecting || self.state == .live else {
                    continuation.resume()
                    return
                }
                self.waiters.append(continuation)
                if self.isOpen && self.waiters.count == 1 { self.sendTermination() }
                self.queue.asyncAfter(deadline: .now() + timeout) {
                    if self.state != .finished { self.set(.failed("pas de réponse à la fin de la session")) }
                }
            }
        }
        return queue.sync { state == .finished ? allWords() : nil }
    }

    private func sendTermination() {
        task?.send(.string("{\"type\":\"Terminate\"}")) { [weak self] error in
            if let error, let self { self.queue.async { self.set(.failed(error.localizedDescription)) } }
        }
    }

    public func cancel() {
        queue.async {
            self.task?.cancel(with: .goingAway, reason: nil)
            self.session?.invalidateAndCancel()
        }
    }

    // MARK: Private, on `queue`

    private func allWords() -> [Word] {
        turns.keys.sorted().flatMap { turns[$0] ?? [] }
    }

    private func set(_ new: State) {
        guard state != new, state != .finished else { return }
        if case .failed = state { return }
        state = new
        if new != .connecting, new != .live {
            waiters.forEach { $0.resume() }
            waiters = []
            session?.finishTasksAndInvalidate()
        }
        DispatchQueue.main.async { self.onState?(new) }
    }

    private func receive() {
        task?.receive { [weak self] result in
            guard let self else { return }
            switch result {
            case .failure(let error):
                self.set(.failed(error.localizedDescription))
            case .success(let message):
                if case .string(let text) = message { self.handle(text) }
                self.receive()
            }
        }
    }

    private func handle(_ text: String) {
        onRaw?(text)
        guard let object = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
              let type = object["type"] as? String else { return }
        switch type {
        case "Begin":
            set(.live)
        case "Turn":
            guard let order = object["turn_order"] as? Int else { return }
            let words = (object["words"] as? [[String: Any]] ?? []).compactMap { word -> Word? in
                guard let text = word["text"] as? String, !text.isEmpty,
                      let start = (word["start"] as? NSNumber)?.intValue,
                      let end = (word["end"] as? NSNumber)?.intValue else { return nil }
                return Word(text: text, start: start, end: end)
            }
            turns[order] = words
            let all = allWords()
            DispatchQueue.main.async { self.onWords?(all) }
        case "Termination":
            set(.finished)
        case "Error":
            set(.failed(object["error"] as? String ?? "erreur du service"))
        default:
            break
        }
    }

    public func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask,
                           didOpenWithProtocol protocol: String?) {
        isOpen = true
        for chunk in backlog { webSocketTask.send(.data(chunk)) { _ in } }
        backlog = []
        if !waiters.isEmpty { sendTermination() }
    }

    public func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask,
                           didCloseWith closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?) {
        let detail = reason.flatMap { String(data: $0, encoding: .utf8) } ?? "code \(closeCode.rawValue)"
        set(.failed("connexion fermée (\(detail))"))
    }

    public func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error { set(.failed(error.localizedDescription)) }
    }
}
