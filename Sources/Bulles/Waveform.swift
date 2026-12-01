@preconcurrency import AppKit
import QuartzCore
import SwiftUI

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

/// Live audio waveform: thin rounded bars mirrored around the centre, low frequencies in
/// the middle, and dots where there is no sound.
final class WaveformNSView: NSView {
    var feed: WaveformFeed?
    var barWidth: CGFloat = 3
    var gap: CGFloat = 3

    private var shown: [Float] = []
    private var timer: Timer?

    override var isOpaque: Bool { false }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        timer?.invalidate()
        timer = nil
        guard window != nil else { return }
        let timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func tick() {
        var target = feed?.bands ?? []
        // No audio for a moment: let the bars fall back to dots.
        if CACurrentMediaTime() - (feed?.updatedAt ?? 0) > 0.3 { target = [] }
        let count = max(target.count, shown.count)
        guard count > 0 else { return }
        if shown.count < count { shown += [Float](repeating: 0, count: count - shown.count) }

        var changed = false
        for i in 0..<count {
            let goal = i < target.count ? target[i] : 0
            let step = goal > shown[i] ? Float(0.55) : Float(0.22)
            let next = shown[i] + (goal - shown[i]) * step
            if abs(next - shown[i]) > 0.002 { changed = true }
            shown[i] = next
        }
        if changed { needsDisplay = true }
    }

    /// Value at a position between the centre (0) and an edge (1).
    private func value(at position: CGFloat) -> CGFloat {
        guard shown.count > 1 else { return CGFloat(shown.first ?? 0) }
        let exact = position * CGFloat(shown.count - 1)
        let lower = min(Int(exact), shown.count - 2)
        let fraction = exact - CGFloat(lower)
        return CGFloat(shown[lower]) * (1 - fraction) + CGFloat(shown[lower + 1]) * fraction
    }

    override func draw(_ dirtyRect: NSRect) {
        let count = max(1, Int((bounds.width + gap) / (barWidth + gap)))
        let left = (bounds.width - (CGFloat(count) * (barWidth + gap) - gap)) / 2
        let centre = CGFloat(count - 1) / 2

        for i in 0..<count {
            let position = centre > 0 ? abs(CGFloat(i) - centre) / centre : 0
            let level = value(at: position)
            let x = left + CGFloat(i) * (barWidth + gap)
            let fade = 0.85 - 0.4 * position
            if level < 0.07 {
                NSColor.labelColor.withAlphaComponent(fade * 0.4).setFill()
                NSBezierPath(ovalIn: CGRect(x: x, y: bounds.midY - barWidth / 2, width: barWidth, height: barWidth)).fill()
            } else {
                let height = max(barWidth * 2, level * bounds.height)
                NSColor.labelColor.withAlphaComponent(fade).setFill()
                let bar = CGRect(x: x, y: bounds.midY - height / 2, width: barWidth, height: height)
                NSBezierPath(roundedRect: bar, xRadius: barWidth / 2, yRadius: barWidth / 2).fill()
            }
        }
    }
}

struct Waveform: NSViewRepresentable {
    let feed: WaveformFeed
    var barWidth: CGFloat = 3
    var gap: CGFloat = 3

    func makeNSView(context: Context) -> WaveformNSView {
        let view = WaveformNSView()
        view.feed = feed
        view.barWidth = barWidth
        view.gap = gap
        return view
    }

    func updateNSView(_ view: WaveformNSView, context: Context) {
        view.feed = feed
    }
}
