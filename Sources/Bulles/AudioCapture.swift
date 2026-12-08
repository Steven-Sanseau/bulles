import AVFoundation
import BullesCore
import QuartzCore
import CoreAudio

/// Captures the microphone as 16 kHz mono 16-bit PCM: written to a WAV file, and handed out
/// in 100 ms chunks for live transcription. Both carry exactly the same samples, so a word
/// time from the live transcript is also a position in the file.
final class AudioCapture {
    /// 100 ms of audio (the last chunk of a recording is padded with silence).
    var onChunk: ((Data) -> Void)?
    /// Frequency bands of the input, each from 0 to 1, for the waveform. On the main queue.
    var onSpectrum: (([Float]) -> Void)?

    private var engine: AVAudioEngine?
    private let target = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: true)!
    private let spectrum = Spectrum(bandCount: 24)
    private var converter: AVAudioConverter?
    private var file: AVAudioFile?
    private var leftover = Data()
    private var frames: Int64 = 0
    private var firstSampleTime: CFTimeInterval?
    // Hardware setup, route changes and shutdown run in order. The tap only uses samplesLock.
    private let routes = DispatchQueue(label: "app.bulles.microphone-route")
    private let samplesLock = NSLock()
    private var generation = 0
    private var monitor: DispatchSourceTimer?
    private var inputID: AudioDeviceID = 0
    private var lastBufferTime: CFTimeInterval = 0
    private var recording = false
    private var needsAlignment = false

    var isRecording: Bool { samplesLock.withLock { recording } }
    private static let chunkBytes = 3200

    var timeMs: Int {
        samplesLock.withLock {
            guard recording, let firstSampleTime else { return 0 }
            return max(0, Int((CACurrentMediaTime() - firstSampleTime) * 1000))
        }
    }

    private static func defaultInput() -> AudioDeviceID {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var device: AudioDeviceID = 0
        var size = UInt32(MemoryLayout.size(ofValue: device))
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr else { return 0 }
        return device
    }

    func start(to url: URL) throws {
        try routes.sync {
            file = try AVAudioFile(forWriting: url, settings: target.settings, commonFormat: .pcmFormatInt16, interleaved: true)
            leftover = Data()
            frames = 0
            samplesLock.withLock {
                firstSampleTime = CACurrentMediaTime()
                needsAlignment = true
            }
            do {
                try openInput(Self.defaultInput())
            } catch {
                file = nil
                throw error
            }
            samplesLock.withLock { recording = true }
            let timer = DispatchSource.makeTimerSource(queue: routes)
            timer.schedule(deadline: .now() + 0.3, repeating: 0.3)
            timer.setEventHandler { [weak self] in self?.checkRoute() }
            monitor = timer
            timer.resume()
        }
    }

    private func openInput(_ id: AudioDeviceID) throws {
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.inputFormat(forBus: 0)
        guard id != 0, format.sampleRate > 0, format.channelCount > 0 else {
            throw NSError(domain: "Bulles", code: 1, userInfo: [NSLocalizedDescriptionKey: "Aucun micro disponible."])
        }
        let token = samplesLock.withLock { generation }
        input.installTap(onBus: 0, bufferSize: AVAudioFrameCount(format.sampleRate / 20), format: nil) { [weak self] buffer, time in
            guard let self else { return }
            self.samplesLock.withLock {
                guard token == self.generation else { return }
                self.lastBufferTime = CACurrentMediaTime()
                self.process(buffer, at: time)
            }
        }
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            throw error
        }
        inputID = id
        self.engine = engine
        samplesLock.withLock { lastBufferTime = CACurrentMediaTime() }
    }

    private func closeInput() {
        samplesLock.withLock {
            generation += 1
            needsAlignment = true
            converter = nil
        }
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
    }

    private func checkRoute() {
        guard monitor != nil else { return }
        let current = Self.defaultInput()
        let stalled = samplesLock.withLock { CACurrentMediaTime() - lastBufferTime > 2 }
        if current == inputID, engine?.isRunning == true, !stalled { return }
        closeInput()
        padUntil(CACurrentMediaTime())
        if current != 0 { try? openInput(current) }
    }

    func stop() -> Int {
        routes.sync {
            guard monitor != nil else { return 0 }
            monitor?.cancel()
            monitor = nil
            let end = CACurrentMediaTime()
            closeInput()
            samplesLock.withLock { recording = false }
            padUntil(end)
            return finishAudio()
        }
    }

    private func padUntil(_ time: CFTimeInterval) {
        guard let firstSampleTime else { return }
        let end = Int64(max(0, time - firstSampleTime) * target.sampleRate)
        while frames < end {
            let count = Int(min(16000, end - frames))
            guard let silence = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: AVAudioFrameCount(count)) else { return }
            silence.frameLength = silence.frameCapacity
            silence.int16ChannelData![0].update(repeating: 0, count: count)
            write(silence)
        }
    }

    private func finishAudio() -> Int {
        if !leftover.isEmpty {
            leftover.append(Data(count: Self.chunkBytes - leftover.count))
            onChunk?(leftover)
            leftover = Data()
        }
        file = nil
        converter = nil
        return Int(frames / 16)
    }

    func process(_ buffer: AVAudioPCMBuffer, at time: AVAudioTime) {
        guard buffer.frameLength > 0 else { return }
        if converter?.inputFormat != buffer.format {
            converter = AVAudioConverter(from: buffer.format, to: target)
        }
        guard let converter else { return }
        let sampleTime = time.isHostTimeValid
            ? AVAudioTime.seconds(forHostTime: time.hostTime)
            : CACurrentMediaTime() - Double(buffer.frameLength) / buffer.format.sampleRate
        if firstSampleTime == nil { firstSampleTime = sampleTime }
        if needsAlignment || sampleTime - firstSampleTime! - Double(frames) / target.sampleRate > 0.15 {
            padUntil(sampleTime)
            needsAlignment = false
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
        guard status != .error, converted.frameLength > 0 else { return }
        write(converted)
    }

    private func write(_ converted: AVAudioPCMBuffer) {
        let samples = converted.int16ChannelData!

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
