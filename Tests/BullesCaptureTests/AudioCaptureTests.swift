import AVFoundation
import XCTest
@testable import Bulles

final class AudioCaptureTests: XCTestCase {
    func testMicrophoneRateChangesKeepProducingPCMChunks() throws {
        let capture = AudioCapture()
        var chunkCount = 0
        capture.onChunk = { data in
            XCTAssertEqual(data.count, 3200)
            chunkCount += 1
        }
        for (rate, channels) in [(44_100.0, 1), (24_000.0, 1), (48_000.0, 2)] {
            let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: rate, channels: AVAudioChannelCount(channels)))
            let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(rate)))
            buffer.frameLength = buffer.frameCapacity
            for channel in 0..<channels {
                buffer.floatChannelData![channel].update(repeating: 0.25, count: Int(buffer.frameLength))
            }
            let before = chunkCount
            capture.process(buffer, at: AVAudioTime(hostTime: mach_absolute_time()))
            XCTAssertTrue((9...10).contains(chunkCount - before), "One second at \(rate) Hz")
        }
    }

    func testLostMicrophoneTimeIsSilentInTheTranscriptStream() throws {
        let capture = AudioCapture()
        var chunks: [Data] = []
        capture.onChunk = { chunks.append($0) }
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 16_000))
        buffer.frameLength = buffer.frameCapacity
        buffer.floatChannelData![0].update(repeating: 0.5, count: 16_000)
        for second in [1.0, 4.0] {
            capture.process(buffer, at: AVAudioTime(hostTime: AVAudioTime.hostTime(forSeconds: second)))
        }
        XCTAssertEqual(chunks.count, 40)
        guard chunks.count == 40 else { return }
        XCTAssertTrue(chunks[10..<30].allSatisfy { $0.allSatisfy { $0 == 0 } })
        XCTAssertTrue(chunks[30..<40].allSatisfy { $0.contains { $0 != 0 } })
    }
}
