import AVFoundation
import XCTest
@testable import Bulles

final class MovieAudioTests: XCTestCase {
    func testMovieContainsRecordedAudioAtItsOriginalOffset() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("ecran.mov")
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 64, AVVideoHeightKey: 64
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        var pixelBuffer: CVPixelBuffer?
        XCTAssertEqual(CVPixelBufferCreate(nil, 64, 64, kCVPixelFormatType_32BGRA, nil, &pixelBuffer), kCVReturnSuccess)
        let frame = try XCTUnwrap(pixelBuffer)
        XCTAssertTrue(adaptor.append(frame, withPresentationTime: .zero))
        writer.endSession(atSourceTime: CMTime(value: 2, timescale: 1))
        input.markAsFinished()
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed)

        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1))
        let samples = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 16_000))
        samples.frameLength = samples.frameCapacity
        samples.floatChannelData![0].update(repeating: 0.25, count: 16_000)
        let file = try AVAudioFile(forWriting: dir.appendingPathComponent("audio.wav"), settings: format.settings)
        try file.write(from: samples)
        file.close()

        try await SpecMovie.attachMicrophone(to: url, offset: CMTime(value: 1, timescale: 2))
        let movie = AVURLAsset(url: url)
        let audio = try await movie.loadTracks(withMediaType: .audio)
        let video = try await movie.loadTracks(withMediaType: .video)
        XCTAssertEqual(video.count, 1)
        let track = try XCTUnwrap(audio.first)
        let segments = try await track.load(.segments)
        let sound = try XCTUnwrap(segments.first { !$0.isEmpty })
        XCTAssertEqual(sound.timeMapping.target.start.seconds, 0.5, accuracy: 0.01)
        XCTAssertEqual(sound.timeMapping.target.duration.seconds, 1, accuracy: 0.01)
    }
}
