@preconcurrency import AppKit
import QuartzCore


/// Latest frequency bands of the microphone. The waveform view reads it on its own timer,
/// so that fast audio updates never go through SwiftUI.
final class WaveformFeed {
    private(set) var bands: [Float] = []
    private(set) var updatedAt: CFTimeInterval = 0

    func push(_ bands: [Float]) {
        self.bands = bands
        updatedAt = CACurrentMediaTime()
    }

    func clear() {
        bands = []
        updatedAt = 0
    }
}
