import Foundation
import QuartzCore

/// Notices when the main thread stops responding.
///
/// A frozen app cannot be stopped from its own panel, and it would keep the microphone
/// open and keep sending audio to the transcription service. The owner uses `onFreeze`
/// to close the microphone and quit instead.
final class Watchdog {
    /// Called on a background thread, once, when the main thread has been silent for `limit` seconds.
    var onFreeze: (() -> Void)?

    private let limit: CFTimeInterval
    private let lock = NSLock()
    private var lastBeat = CACurrentMediaTime()
    private var timer: Timer?

    init(limit: CFTimeInterval = 8) {
        self.limit = limit
    }

    func start() {
        // The common run loop modes keep the timer alive while a menu or an alert is open.
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.lock.lock()
            self.lastBeat = CACurrentMediaTime()
            self.lock.unlock()
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer

        Thread.detachNewThread { [weak self] in
            while let self {
                Thread.sleep(forTimeInterval: 1)
                self.lock.lock()
                let silence = CACurrentMediaTime() - self.lastBeat
                self.lock.unlock()
                if silence > self.limit {
                    self.onFreeze?()
                    return
                }
            }
        }
    }
}
