import AVFoundation
import BullesCore
import QuartzCore

/// Captures the microphone as 16 kHz mono 16-bit PCM: written to a WAV file, and handed out
/// in 100 ms chunks for live transcription. Both carry exactly the same samples, so a word
/// time from the live transcript is also a position in the file.
final class AudioCapture {
    /// 100 ms of audio (the last chunk of a recording is padded with silence).
    var onChunk: ((Data) -> Void)?
    /// Frequency bands of the input, each from 0 to 1, for the waveform. On the main queue.
    var onSpectrum: (([Float]) -> Void)?

    private let engine = AVAudioEngine()
    private let target = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: true)!
    private let spectrum = Spectrum(bandCount: 24)
    private var converter: AVAudioConverter?
    private var file: AVAudioFile?
    private var leftover = Data()
    private var frames: Int64 = 0
    private var firstSampleTime: CFTimeInterval?
    private(set) var isRecording = false

    private static let chunkBytes = 3200

    /// Time since the first recorded sample, on the same timeline as the audio.
    var timeMs: Int {
        guard isRecording, let firstSampleTime else { return 0 }
        return max(0, Int((CACurrentMediaTime() - firstSampleTime) * 1000))
    }

    func start(to url: URL) throws {
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0, let converter = AVAudioConverter(from: format, to: target) else {
            throw NSError(domain: "Bulles", code: 1, userInfo: [NSLocalizedDescriptionKey: "Aucun micro disponible."])
        }
        self.converter = converter
        file = try AVAudioFile(forWriting: url, settings: target.settings, commonFormat: .pcmFormatInt16, interleaved: true)
        leftover = Data()
        frames = 0
        firstSampleTime = nil

        input.installTap(onBus: 0, bufferSize: AVAudioFrameCount(format.sampleRate / 20), format: format) { [weak self] buffer, time in
            self?.process(buffer, at: time)
        }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            file = nil
            throw error
        }
        isRecording = true
    }

    /// Stops and returns the duration of the recorded audio in milliseconds.
    func stop() -> Int {
        guard isRecording else { return 0 }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        isRecording = false
        if !leftover.isEmpty {
            leftover.append(Data(count: Self.chunkBytes - leftover.count))
            onChunk?(leftover)
            leftover = Data()
        }
        file = nil
        converter = nil
        return Int(frames / 16)
    }

    private func process(_ buffer: AVAudioPCMBuffer, at time: AVAudioTime) {
        guard let converter, buffer.frameLength > 0 else { return }
        if firstSampleTime == nil {
            firstSampleTime = time.isHostTimeValid
                ? AVAudioTime.seconds(forHostTime: time.hostTime)
                : CACurrentMediaTime() - Double(buffer.frameLength) / buffer.format.sampleRate
        }
        reportSpectrum(buffer)

        let ratio = target.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 32
        guard let converted = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return }
        var consumed = false
        var error: NSError?
        let status = converter.convert(to: converted, error: &error) { _, inputStatus in
            if consumed {
                inputStatus.pointee = .noDataNow
                return nil
            }
            consumed = true
            inputStatus.pointee = .haveData
            return buffer
        }
        guard status != .error, converted.frameLength > 0, let samples = converted.int16ChannelData else { return }

        try? file?.write(from: converted)
        frames += Int64(converted.frameLength)
        leftover.append(Data(bytes: samples[0], count: Int(converted.frameLength) * 2))
        while leftover.count >= Self.chunkBytes {
            onChunk?(leftover.prefix(Self.chunkBytes))
            leftover.removeFirst(Self.chunkBytes)
        }
    }

    private func reportSpectrum(_ buffer: AVAudioPCMBuffer) {
        guard let onSpectrum, let channels = buffer.floatChannelData else { return }
        let bands = spectrum.bands(channels[0], count: Int(buffer.frameLength), sampleRate: buffer.format.sampleRate)
        DispatchQueue.main.async { onSpectrum(bands) }
    }
}
