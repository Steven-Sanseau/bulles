@preconcurrency import AppKit
import BullesCore
import ImageIO
import Combine
import RocMetal

/// What the floating panel shows during a recording.
final class HUDModel: ObservableObject {
    enum Phase { case preparing, recording, finishing, done }
    enum Live { case connecting, live, offline }

    struct Bubble: Identifiable {
        let id: Int
        var label: String
        var text = ""
        var image: NSImage?
        var imageURL: URL?
        var captureFailed = false
    }

    @Published var phase = Phase.recording
    @Published var seconds = 0
    /// Flips twice a second while recording, for the red dot.
    @Published var blink = true
    @Published var live = Live.connecting
    @Published var penAvailable = false
    @Published var inspecting = false
    @Published var bubbles: [Bubble] = []
    /// Speech not attached to a bubble yet.
    @Published var rest = ""
    var permission: RecordingPermission?
    @Published var warning: String?
    @Published var notice = ""
    /// One line of advice shown with the notice.
    @Published var hint: String?
    @Published var recordShortcut = ""
    @Published var annotateShortcut = ""
    /// Changes whenever the content grows, to keep the list scrolled to the end.
    @Published var revision = 0
    /// A small bar, or the full panel with the bubbles. Remembered from one recording to the next.
    var remembersExpansion = true
    @Published var expanded = UserDefaults.recorder.bool(forKey: "panelExpanded") {
        didSet { if remembersExpansion { UserDefaults.recorder.set(expanded, forKey: "panelExpanded") } }
    }

    var onStop: () -> Void = {}
    var onAnnotate: () -> Void = {}
    var onHide: () -> Void = {}
    var onShowSessions: () -> Void = {}
    /// Size the panel's content wants. SwiftUI may call it from any thread.
    var onSize: (CGSize) -> Void = { _ in }

    /// What is being said right now: the speech not attached yet, else the last bubble.
    var liveText: String {
        rest.isEmpty ? (bubbles.last?.text ?? "") : rest
    }

    func reset() {
        phase = .recording
        seconds = 0
        blink = true
        live = .connecting
        inspecting = false
        bubbles = []
        rest = ""
        permission = nil
        warning = nil
        notice = ""
        hint = nil
        revision += 1
    }

    static func thumbnail(_ url: URL, maxPixels: Int = 900) -> NSImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels,
        ]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return NSImage(cgImage: image, size: NSSize(width: image.width / 2, height: image.height / 2))
    }
}

private final class CapturePanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

final class HUDController {
    let model = HUDModel()
    let feed = WaveformFeed()
    private var panel: NSPanel?
    private var hoverTimer: Timer?
    private var faded = false

    var isVisible: Bool { panel?.isVisible ?? false }
    var frame: CGRect { panel?.frame ?? .zero }

    func show() {
        if panel == nil {
            guard let resources = Bundle.main.resourceURL,
                  let host = try? RocSurface(resources: resources, engineName: "panel", onAction: { [weak self] cmd in
                      guard let self else { return }
                      switch cmd {
                      case "stop": self.model.onStop()
                      case "pen": self.model.onAnnotate()
                      case "expand": self.model.expanded.toggle(); self.updateContent()
                      case "hide": self.hide()
                      case "permission":
                          if let permission = self.model.permission { SettingsModel.openPane(permission.settingsPane) }
                      case "sessions": self.model.onShowSessions()
                      case let command where command.hasPrefix("height "):
                          if let h = Double(command.dropFirst(7)), h.isFinite, let panel = self.panel {
                              let f = panel.frame
                              let height = max(68,min(400,ceil(h)))
                              if height != f.height { panel.setFrame(CGRect(x:f.minX,y:f.maxY-height,width:f.width,height:height),display:true) }
                          }
                      default: break
                      }
                  }) else { return }
            let width: CGFloat = 410
            let panel = CapturePanel(contentRect: CGRect(x: 0, y: 0, width: width, height: 100),
                                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.contentView = host
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.level = .statusBar
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            panel.isMovableByWindowBackground = false
            panel.hidesOnDeactivate = false
            panel.isReleasedWhenClosed = false

            let mouse = NSEvent.mouseLocation
            let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
            if let visible = screen?.visibleFrame {
                panel.setFrameTopLeftPoint(CGPoint(x: visible.maxX - width - 6, y: visible.maxY - 2))
            }
            self.panel = panel
        }
        panel?.orderFrontRegardless()
        updateContent()
        updateHover()
        if hoverTimer == nil {
            // Sample screen coordinates even when another app or the annotation overlay receives mouse events.
            let timer = Timer(timeInterval: 0.08, repeats: true) { [weak self] timer in
                guard let self else { timer.invalidate(); return }
                self.updateContent()
                self.updateHover()
            }
            RunLoop.main.add(timer, forMode: .common)
            hoverTimer = timer
        }
    }

    func hide() {
        hoverTimer?.invalidate()
        hoverTimer = nil
        panel?.orderOut(nil)
        faded = false
        panel?.alphaValue = 1
    }

    private func updateHover() {
        guard let panel else { return }
        let frame = panel.frame
        let point = NSEvent.mouseLocation
        let corner: CGFloat = 28
        let nearSide = min(point.x - frame.minX, frame.maxX - point.x) < corner
        let nearEnd = min(point.y - frame.minY, frame.maxY - point.y) < corner
        let overTranscript = frame.maxY - point.y > 76
        let shouldFade = model.phase == .recording && overTranscript && frame.contains(point) && !(nearSide && nearEnd)
        guard faded != shouldFade else { return }
        faded = shouldFade
        NSAnimationContext.runAnimationGroup { context in
            context.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.14
            panel.animator().alphaValue = shouldFade ? 0.18 : 1
        }
    }

    func move(to topLeft: CGPoint) {
        panel?.setFrameTopLeftPoint(topLeft)
    }

    private var previous = [String]()
    private func updateContent() {
        guard let panel, let surface = panel.contentView as? RocSurface else { return }
        let status: String
        switch model.phase {
        case .recording: status = model.live == .live ? "Direct" : (model.live == .connecting ? "Connexion…" : "Hors direct")
        case .preparing: status = "Préparation de la capture…"
        case .finishing: status = "Transcription en cours…"
        case .done: status = model.notice
        }
        let levels = (0..<12).map { index -> String in
            let value: Float = index < feed.bands.count && CACurrentMediaTime() - feed.updatedAt < 0.4 ? feed.bands[index] : 0
            return String(Int(2 + min(1, max(0, value)) * 13))
        }.joined(separator: ",")
        var previews: [String] = []
        for bubble in model.bubbles.reversed() {
            if !bubble.captureFailed, let path = bubble.imageURL?.path {
                previews.append(path)
                if previews.count == 3 { break }
            }
        }
        let fields = ["hud", model.permission != nil && model.phase == .done ? "permission" : String(describing: model.phase), String(format: "%d:%02d", model.seconds / 60, model.seconds % 60),
                      status, model.warning ?? Segmenter.tail(model.liveText, limit: model.expanded ? 220 : 80),
                      model.inspecting ? "on" : "", model.penAvailable ? "on" : "", model.expanded ? "on" : "", levels]
            + [String(previews.count)] + previews.reversed()
            + model.bubbles.suffix(3).map { "#\($0.id)  " + $0.text }
        guard previous != fields else { return }
        previous = fields
        surface.update(fields)
    }
}
