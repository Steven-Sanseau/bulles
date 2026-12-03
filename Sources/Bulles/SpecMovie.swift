import AppKit
import ScreenCaptureKit

/// The movie records the display under the pointer, with microphone audio. The existing
/// audio pipeline also keeps its timestamped PCM stream for the session transcript.
final class SpecMovie: NSObject, SCRecordingOutputDelegate {
    private var stream: SCStream?
    private var recording: SCRecordingOutput?
    private var completion: AsyncStream<String?>.Continuation?
    private var events: AsyncStream<String?>?

    func start(at url: URL) async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let point = CGEvent(source: nil)?.location ?? .zero
        guard let display = content.displays.first(where: { CGDisplayBounds($0.displayID).contains(point) }) else {
            throw NSError(domain: "Bulles", code: 2, userInfo: [NSLocalizedDescriptionKey: "Écran indisponible."])
        }
        let config = SCStreamConfiguration()
        config.width = display.width
        config.height = display.height
        config.minimumFrameInterval = CMTime(value: 1, timescale: 30)
        config.captureMicrophone = true
        config.showsCursor = true
        let capture = SCStream(filter: SCContentFilter(display: display, excludingWindows: []), configuration: config, delegate: nil)
        let file = SCRecordingOutputConfiguration()
        file.outputURL = url
        file.outputFileType = .mov
        let output = SCRecordingOutput(configuration: file, delegate: self)
        let pair = AsyncStream<String?>.makeStream()
        events = pair.stream
        completion = pair.continuation
        try capture.addRecordingOutput(output)
        try await capture.startCapture()
        stream = capture
        recording = output
    }

    func stop() async throws {
        guard let stream, let events else { return }
        defer { self.stream = nil; recording = nil; completion = nil }
        try await stream.stopCapture()
        for await error in events {
            if let error { throw NSError(domain: "Bulles", code: 3, userInfo: [NSLocalizedDescriptionKey: error]) }
            break
        }
    }

    func recordingOutputDidStartRecording(_ recordingOutput: SCRecordingOutput) {}
    func recordingOutputDidFinishRecording(_ recordingOutput: SCRecordingOutput) {
        completion?.finish()
    }
    func recordingOutput(_ recordingOutput: SCRecordingOutput, didFailWithError error: Error) {
        completion?.yield(error.localizedDescription)
        completion?.finish()
    }
}
