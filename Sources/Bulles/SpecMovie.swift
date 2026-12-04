import AppKit
import VideoToolbox
@preconcurrency import ScreenCaptureKit

/// A display chosen in the system picker is authorized for this recording.
@MainActor
private final class DisplayChoice: NSObject, SCContentSharingPickerObserver {
    private var answer: CheckedContinuation<SCContentFilter, Error>?
    func choose() async throws -> SCContentFilter {
        let picker = SCContentSharingPicker.shared
        var config = SCContentSharingPickerConfiguration()
        config.allowedPickerModes = [.singleDisplay]
        config.allowsChangingSelectedContent = false
        picker.defaultConfiguration = config
        picker.add(self)
        picker.isActive = true
        defer { picker.remove(self) }
        return try await withCheckedThrowingContinuation { continuation in
            answer = continuation
            picker.present(using: .display)
        }
    }
    private func finish(_ result: Result<SCContentFilter, Error>) {
        answer?.resume(with: result)
        answer = nil
    }
    nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker, didUpdateWith filter: SCContentFilter, for stream: SCStream?) {
        Task { @MainActor in self.finish(.success(filter)) }
    }
    nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker, didCancelFor stream: SCStream?) {
        Task { @MainActor in self.finish(.failure(CocoaError(.userCancelled))) }
    }
    nonisolated func contentSharingPickerStartDidFailWithError(_ error: Error) {
        Task { @MainActor in self.finish(.failure(error)) }
    }
}

/// The movie records the display under the pointer, with microphone audio. The existing
/// audio pipeline also keeps its timestamped PCM stream for the session transcript.
final class SpecMovie: NSObject, SCRecordingOutputDelegate, SCStreamOutput {
    private var stream: SCStream?
    private var recording: SCRecordingOutput?
    private var completion: AsyncStream<String?>.Continuation?
    private var events: AsyncStream<String?>?

    static func permissionError(_ error: Error) -> RecordingPermission? {
        if let permission = error as? RecordingPermission { return permission }
        let ns = error as NSError
        return ns.domain == SCStreamErrorDomain && ns.code == SCStreamError.Code.userDeclined.rawValue ? .screen : nil
    }

    struct Frame {
        let pixels: CVPixelBuffer
        let bounds: CGRect

        func crop(_ region: CGRect) throws -> (CGImage, CGFloat) {
            var image: CGImage?
            guard VTCreateCGImageFromCVPixelBuffer(pixels, options: nil, imageOut: &image) == noErr, let image else { throw Capture.Failure.frameUnavailable }
            let scale = CGFloat(image.width) / bounds.width
            let sy = CGFloat(image.height) / bounds.height
            let rect = CGRect(x: (region.minX-bounds.minX)*scale, y: (region.minY-bounds.minY)*sy,
                              width: region.width*scale, height: region.height*sy).integral
            guard let crop = image.cropping(to: rect) else { throw Capture.Failure.frameUnavailable }
            return (crop, scale)
        }
    }

    private let frames = DispatchQueue(label: "app.bulles.annotation-frame")
    private var screenBounds = CGRect.zero
    private var latest: CVPixelBuffer?

    func snapshot() -> Frame? {
        frames.sync { latest.map { Frame(pixels: $0, bounds: screenBounds) } }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen,
              let metadata = (CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[SCStreamFrameInfo:Any]])?.first,
              let raw = metadata[.status] as? Int, let status = SCFrameStatus(rawValue: raw) else { return }
        switch status {
        case .complete: latest = sample.imageBuffer
        case .idle: break
        default: latest = nil
        }
    }

    // The picker grants access to its filter. Reuse that exact filter across clips.
    @MainActor private static var sharedDisplay: SCContentFilter?

    @MainActor private func recordingFilter() async throws -> SCContentFilter {
        if let shared = Self.sharedDisplay { return shared }
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            let pointer = CGEvent(source: nil)?.location ?? .zero
            guard let display = content.displays.first(where: { CGDisplayBounds($0.displayID).contains(pointer) })
                    ?? content.displays.first(where: { $0.displayID == CGMainDisplayID() })
                    ?? content.displays.first else { throw Capture.Failure.noDisplay }
            return SCContentFilter(display: display, excludingWindows: [])
        } catch where Self.permissionError(error) == .screen {
            do {
                let shared = try await DisplayChoice().choose()
                Self.sharedDisplay = shared
                return shared
            } catch {
                SCContentSharingPicker.shared.isActive = false
                throw error
            }
        }
    }

    @MainActor func start(at url: URL) async throws {
        let filter = try await recordingFilter()
        do {
            try await start(at: url, filter: filter)
        } catch {
            if filter === Self.sharedDisplay && Self.permissionError(error) == .screen {
                Self.sharedDisplay = nil
                SCContentSharingPicker.shared.isActive = false
            }
            throw error
        }
    }

    @MainActor private func start(at url: URL, filter: SCContentFilter) async throws {
        guard let display = filter.includedDisplays.first else { throw Capture.Failure.noDisplay }
        let config = SCStreamConfiguration()
        config.width = max(2, Int(filter.contentRect.width))
        config.height = max(2, Int(filter.contentRect.height))
        config.minimumFrameInterval = CMTime(value: 1, timescale: 30)
        config.captureMicrophone = true
        config.showsCursor = true
        frames.sync { screenBounds = CGDisplayBounds(display.displayID) }
        let capture = SCStream(filter: filter, configuration: config, delegate: nil)
        let file = SCRecordingOutputConfiguration()
        file.outputURL = url
        file.outputFileType = .mov
        let output = SCRecordingOutput(configuration: file, delegate: self)
        let pair = AsyncStream<String?>.makeStream()
        events = pair.stream
        completion = pair.continuation
        try capture.addStreamOutput(self, type: .screen, sampleHandlerQueue: frames)
        try capture.addRecordingOutput(output)
        try await capture.startCapture()
        stream = capture
        recording = output
    }

    @MainActor func stop() async throws {
        defer { frames.sync { latest = nil } }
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
