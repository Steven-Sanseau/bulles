import AVFoundation
import BullesCore

struct SpeechSelection {
    let provider: SpeechProvider
    let model: String
    let language: String?

    static var provider: SpeechProvider {
        UserDefaults.recorder.string(forKey: "speechProvider").flatMap(SpeechProvider.init)
            ?? (KeyStore.key(for: .assemblyai, allowPrompt: false) == nil ? .openai : .assemblyai)
    }

    init(language: String) {
        provider = Self.provider
        model = UserDefaults.recorder.string(forKey: "speechModel." + provider.rawValue) ?? provider.defaultModel
        self.language = language == "auto" ? nil : language
    }

    func stream(key: String) -> LiveSpeech {
        if provider == .assemblyai { return AssemblyAIStream(key: key, language: language) }
        return FileSpeechStream(SpeechClient(provider: provider, key: key, model: model, language: language))
    }

    func client() throws -> SpeechClient {
        guard let key = KeyStore.key(for: provider) else { throw Pipeline.MissingKey(provider: provider) }
        return SpeechClient(provider: provider, key: key, model: model, language: language)
    }
}

protocol LiveSpeech: AnyObject {
    var onWords: (([Word]) -> Void)? { get set }
    var onState: ((AssemblyAIStream.State) -> Void)? { get set }
    func start()
    func send(_ pcm: Data)
    func finish(timeout: TimeInterval) async -> [Word]?
    func cancel()
}
extension AssemblyAIStream: LiveSpeech {}

/// All HTTP providers consume the same microphone intervals, including the final partial one.
final class FileSpeechStream: LiveSpeech {
    var onWords: (([Word]) -> Void)?
    var onState: ((AssemblyAIStream.State) -> Void)?
    private let client: SpeechClient
    private let channel = AsyncThrowingStream<Data, Error>.makeStream(bufferingPolicy: .bufferingOldest(600))
    private var worker: Task<[Word]?, Never>?
    private static let window = 4 * 32000

    init(_ client: SpeechClient) { self.client = client }

    func start() {
        onState?(.connecting)
        worker = Task {
            var pending = Data()
            var offset = 0
            var words: [Word] = []
            func submit() async throws {
                words += try await client.transcribe(pcm: pending, offsetMs: offset)
                offset += pending.count / 32
                pending.removeAll(keepingCapacity: true)
                let snapshot = words
                await MainActor.run {
                    self.onState?(.live)
                    self.onWords?(snapshot)
                }
            }
            do {
                for try await data in channel.stream {
                    try Task.checkCancellation()
                    pending.append(data)
                    if pending.count >= Self.window { try await submit() }
                }
                try Task.checkCancellation()
                if !pending.isEmpty { try await submit() }
                return words
            } catch {
                channel.continuation.finish()
                await MainActor.run { self.onState?(.failed(error.localizedDescription)) }
                return nil
            }
        }
    }

    func send(_ pcm: Data) {
        if case .dropped = channel.continuation.yield(pcm) {
            channel.continuation.finish(throwing: URLError(.dataLengthExceedsMaximum))
        }
    }

    func finish(timeout: TimeInterval) async -> [Word]? {
        channel.continuation.finish()
        return await worker?.value
    }

    func cancel() {
        worker?.cancel()
        channel.continuation.finish()
    }

    static func transcribe(file: URL, client: SpeechClient, language: String?) async throws -> SpeechTranscript {
        let audio = try AVAudioFile(forReading: file, commonFormat: .pcmFormatInt16, interleaved: true)
        let format = audio.processingFormat
        guard format.channelCount == 1, format.sampleRate == 16000,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(window / 2)) else {
            throw NSError(domain: "Bulles.STT", code: 1, userInfo: [NSLocalizedDescriptionKey: "Le fichier doit être un WAV mono à 16 kHz."])
        }
        var words: [Word] = []
        while audio.framePosition < audio.length {
            let offset = Int(audio.framePosition / 16)
            try audio.read(into: buffer)
            guard buffer.frameLength > 0, let samples = buffer.int16ChannelData else { throw URLError(.cannotDecodeContentData) }
            words += try await client.transcribe(pcm: Data(bytes: samples[0], count: Int(buffer.frameLength) * 2), offsetMs: offset)
        }
        return SpeechTranscript(text: Segmenter.text(words), words: words, language: language)
    }
}
