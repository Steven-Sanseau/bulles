@preconcurrency import AppKit
import BullesCore
import ImageIO
import SwiftUI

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
    @Published var warning: String?
    @Published var notice = ""
    /// One line of advice shown with the notice.
    @Published var hint: String?
    @Published var recordShortcut = ""
    @Published var annotateShortcut = ""
    /// Changes whenever the content grows, to keep the list scrolled to the end.
    @Published var revision = 0
    /// A small bar, or the full panel with the bubbles. Remembered from one recording to the next.
    @Published var expanded = UserDefaults.standard.bool(forKey: "panelExpanded") {
        didSet { UserDefaults.standard.set(expanded, forKey: "panelExpanded") }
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

/// Capsule button: solid for the main action, lightly tinted for the others.
private struct PillButtonStyle: ButtonStyle {
    var prominent = false
    @Environment(\.colorScheme) private var scheme

    func makeBody(configuration: Configuration) -> some View {
        // Explicit colours: on glass, the semantic ones turn translucent and the main button would fade away.
        let ink: Color = scheme == .dark ? .white : .black
        let paper: Color = scheme == .dark ? .black : .white
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .foregroundStyle(prominent ? paper : ink)
            .background(Capsule().fill(prominent ? ink : ink.opacity(0.08)))
            .overlay(Capsule().strokeBorder(ink.opacity(prominent ? 0 : 0.16), lineWidth: 1))
            .opacity(configuration.isPressed ? 0.6 : 1)
            .contentShape(Capsule())
    }
}

/// Small round button that holds one symbol.
private struct IconButtonStyle: ButtonStyle {
    var prominent = false
    @Environment(\.colorScheme) private var scheme

    func makeBody(configuration: Configuration) -> some View {
        let ink: Color = scheme == .dark ? .white : .black
        let paper: Color = scheme == .dark ? .black : .white
        configuration.label
            .font(.system(size: 10.5, weight: .bold))
            .frame(width: 26, height: 26)
            .foregroundStyle(prominent ? paper : ink)
            .background(Circle().fill(prominent ? ink : ink.opacity(0.1)))
            .opacity(configuration.isPressed ? 0.6 : 1)
            .contentShape(Circle())
    }
}

struct HUDView: View {
    @ObservedObject var model: HUDModel
    let feed: WaveformFeed
    @State private var listHeight: CGFloat = 0

    static let compactWidth: CGFloat = 316
    static let expandedWidth: CGFloat = 384
    /// Transparent room around the glass.
    static let margin: CGFloat = 10
    private static let accent = Color(red: 1.0, green: 0.35, blue: 0.2)

    var body: some View {
        let radius: CGFloat = model.expanded ? 26 : 20
        Group {
            if model.expanded { full } else { compact }
        }
        .frame(width: model.expanded ? Self.expandedWidth : Self.compactWidth)
        .fixedSize(horizontal: false, vertical: true)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(Self.accent.opacity(model.inspecting ? 0.9 : 0), lineWidth: 2)
        )
        .onGeometryChange(for: CGSize.self) { $0.size } action: { model.onSize($0) }
        .padding(Self.margin)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
    }

    private var clock: String {
        String(format: "%d:%02d", model.seconds / 60, model.seconds % 60)
    }

    private func iconButton(_ symbol: String, _ help: String, prominent: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol) }
            .buttonStyle(IconButtonStyle(prominent: prominent))
            .help(help)
    }

    private func badge(_ number: Int, size: CGFloat = 22) -> some View {
        Text("\(number)").font(.system(size: size * 0.55, weight: .bold)).foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(Circle().fill(Self.accent))
            .overlay(Circle().strokeBorder(.white.opacity(0.9), lineWidth: 1.5))
    }

    // MARK: Small bar

    private var compact: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 7) {
                switch model.phase {
                case .recording:
                    Circle().fill(Color.red).frame(width: 9, height: 9).opacity(model.blink ? 1 : 0.3)
                    Text(clock).font(.system(size: 13, weight: .semibold)).monospacedDigit()
                    if model.live == .offline {
                        Image(systemName: "wifi.slash").font(.system(size: 10)).foregroundStyle(.orange)
                            .help("Direct interrompu : la transcription sera faite à l'arrêt")
                    }
                    Waveform(feed: feed, barWidth: 2, gap: 2)
                        .frame(height: 22)
                        .frame(maxWidth: .infinity)
                    if !model.bubbles.isEmpty {
                        badge(model.bubbles.count, size: 20).help("Bulles créées")
                    }
                    if model.penAvailable {
                        Button { model.onAnnotate() } label: { Label(model.inspecting ? "Fin" : "Stylo", systemImage: "pencil.tip") }
                            .labelStyle(.titleAndIcon)
                            .fixedSize()
                            .buttonStyle(PillButtonStyle(prominent: model.inspecting))
                    } else { iconButton("scope", "Annoter un élément") { model.onAnnotate() } }
                    iconButton("stop.fill", "Arrêter et copier (\(model.recordShortcut))", prominent: true) { model.onStop() }
                    iconButton("chevron.down", "Afficher les bulles et les captures") { model.expanded = true }
                    iconButton("eye.slash", "Masquer le panneau : l'enregistrement continue") { model.onHide() }
                case .preparing:
                    ProgressView().controlSize(.small)
                    Text("Préparation de la capture…")
                case .finishing:
                    ProgressView().controlSize(.small)
                    Text("Finalisation…").font(.system(size: 13, weight: .semibold))
                    Spacer()
                case .done:
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    Text(model.notice).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Spacer()
                    iconButton("list.bullet", "Voir les enregistrements") { model.onShowSessions() }
                    iconButton("xmark", "Fermer") { model.onHide() }
                }
            }
            .frame(height: 26)
            if model.phase == .recording || model.warning != nil || model.hint != nil {
                compactLine
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    /// Two lines under the bar: the end of what is being said, or what needs attention.
    private var compactLine: some View {
        let live = Segmenter.tail(model.liveText, limit: 84)
        let (text, style): (String, AnyShapeStyle) = {
            if let warning = model.warning { return (warning, AnyShapeStyle(.orange)) }
            if model.inspecting { return ((model.penAvailable ? "Entoure une zone et relâche pour la capturer · Échap pour quitter" : "Clique sur l'élément à annoter · ↑ bloc parent · esc annule"), AnyShapeStyle(Self.accent)) }
            if model.phase != .recording { return (model.hint ?? "", AnyShapeStyle(.secondary)) }
            if live.isEmpty { return ("Parle, le texte s'affiche ici en direct.", AnyShapeStyle(.tertiary)) }
            return (live, AnyShapeStyle(.primary))
        }()
        return Text(text)
            .font(.system(size: 12))
            .foregroundStyle(style)
            .lineLimit(2, reservesSpace: model.phase == .recording)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Full panel

    private var full: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 14) {
                header
                Waveform(feed: feed)
                    .frame(height: 48)
                    .opacity(model.phase == .recording ? 1 : 0.45)
                if let warning = model.warning {
                    Label(warning, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !model.bubbles.isEmpty || model.phase == .recording || !model.rest.isEmpty {
                    transcript
                }
            }
            .padding(18)
            Divider().opacity(0.6)
            controls
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                switch model.phase {
                case .recording:
                    Circle().fill(Color.red).frame(width: 9, height: 9).opacity(model.blink ? 1 : 0.3)
                    Text("Enregistrement").font(.system(size: 16, weight: .semibold))
                case .preparing:
                    ProgressView().controlSize(.small)
                    Text("Préparation de la capture…")
                case .finishing:
                    ProgressView().controlSize(.small)
                    Text("Finalisation…").font(.system(size: 16, weight: .semibold))
                case .done:
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    Text(model.notice).font(.system(size: 16, weight: .semibold)).lineLimit(1)
                }
                Spacer()
                if model.phase == .recording { liveChip }
                Text(clock).font(.system(size: 14, weight: .medium)).monospacedDigit().foregroundStyle(.secondary)
                iconButton("chevron.up", "Réduire en petite barre") { model.expanded = false }
                iconButton("eye.slash", "Masquer le panneau : l'enregistrement continue") { model.onHide() }
            }
            if model.phase == .recording {
                Text(model.inspecting
                     ? (model.penAvailable ? "Entoure une zone et relâche pour la capturer · Échap pour quitter" : "Clique sur l'élément à annoter · ↑ bloc parent · esc annule")
                     : "\(model.annotateShortcut) pour attacher ce que tu dis à un élément de l'écran")
                    .font(.system(size: 12))
                    .foregroundStyle(model.inspecting ? AnyShapeStyle(Self.accent) : AnyShapeStyle(.secondary))
            } else if let hint = model.hint {
                Text(hint).font(.system(size: 12)).foregroundStyle(.secondary)
            }
        }
    }

    private var liveChip: some View {
        let (text, color): (String, Color) = {
            switch model.live {
            case .connecting: return ("Connexion…", .yellow)
            case .live: return ("Direct", .green)
            case .offline: return ("Hors direct", .orange)
            }
        }()
        return HStack(spacing: 4) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(text).font(.system(size: 11, weight: .medium))
        }
        .padding(.horizontal, 8).padding(.vertical, 3)
        .background(Capsule().fill(.primary.opacity(0.07)))
    }

    private var transcript: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(model.bubbles) { bubbleCard($0) }
                    if model.phase == .recording || !model.rest.isEmpty { restCard }
                    Color.clear.frame(height: 1).id("end")
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { listHeight = $0 }
            }
            .scrollIndicators(.never)
            .frame(height: min(max(listHeight, 1), 380))
            // Cards scrolled out of view fade under the waveform instead of being cut straight.
            .mask(
                VStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
                        .frame(height: listHeight > 380 ? 18 : 0)
                    Color.black
                }
            )
            .onChange(of: model.revision) { _, _ in proxy.scrollTo("end", anchor: .bottom) }
        }
    }

    private func bubbleCard(_ bubble: HUDModel.Bubble) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let image = bubble.image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(alignment: .topLeading) { badge(bubble.id).padding(6) }
                    .onTapGesture { if let url = bubble.imageURL { NSWorkspace.shared.open(url) } }
                    .help("Cliquer pour ouvrir la capture")
            } else {
                RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.primary.opacity(0.05)).frame(height: 46)
                    .overlay(alignment: .leading) { badge(bubble.id).padding(.leading, 8) }
                    .overlay(Text(bubble.captureFailed ? "Capture impossible" : "Capture en cours…")
                        .font(.caption).foregroundStyle(bubble.captureFailed ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary)))
            }
            Text(bubble.label).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary).lineLimit(1)
            Text(bubble.text.isEmpty ? "…" : bubble.text)
                .font(.system(size: 13))
                .foregroundStyle(bubble.text.isEmpty ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.primary))
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(.primary.opacity(0.06)))
    }

    private var restCard: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(model.phase == .recording ? "EN COURS" : "SANS ÉLÉMENT")
                .font(.system(size: 10, weight: .semibold)).kerning(0.6)
                .foregroundStyle(.tertiary)
            Text(model.rest.isEmpty ? "Parle, le texte s'affiche ici en direct." : model.rest)
                .font(.system(size: 14))
                .foregroundStyle(model.rest.isEmpty ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.primary))
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
        .padding(.horizontal, 2)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var controls: some View {
        HStack(spacing: 8) {
            switch model.phase {
            case .recording:
                Button("Arrêter") { model.onStop() }
                    .buttonStyle(PillButtonStyle(prominent: true))
                    .help("Arrêter et copier (\(model.recordShortcut))")
                Button { model.onAnnotate() } label: { Label(model.penAvailable ? (model.inspecting ? "Quitter le stylo" : "Stylo") : "Annoter", systemImage: model.penAvailable ? "pencil.tip" : "scope") }
                    .buttonStyle(PillButtonStyle())
                    .help("Choisir un élément à l'écran (\(model.annotateShortcut))")
                Spacer()
            case .preparing:
                EmptyView()
            case .finishing:
                Text("Dernières phrases en cours de transcription…").font(.system(size: 12)).foregroundStyle(.secondary)
                Spacer()
            case .done:
                Button("Enregistrements") { model.onShowSessions() }.buttonStyle(PillButtonStyle(prominent: true))
                Spacer()
                Button("Fermer") { model.onHide() }.buttonStyle(PillButtonStyle())
            }
        }
    }
}

/// Lets the panel's buttons react to the very first click, although the app is in the background.
private final class PanelHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// The floating panel: always on top, never takes the keyboard focus, can be dragged anywhere.
///
/// The panel's size is set here, on the main thread, from the size the content asks for.
/// Letting SwiftUI resize the window by itself is not safe: it can do so from a rendering
/// thread, which AppKit refuses with an exception that leaves the app frozen.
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
            let host = PanelHostingView(rootView: HUDView(model: model, feed: feed))
            host.sizingOptions = []
            let width = (model.expanded ? HUDView.expandedWidth : HUDView.compactWidth) + 2 * HUDView.margin
            let panel = NSPanel(contentRect: CGRect(x: 0, y: 0, width: width, height: 100),
                                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.contentView = host
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.level = .statusBar
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            panel.isMovableByWindowBackground = true
            panel.hidesOnDeactivate = false
            panel.isReleasedWhenClosed = false

            let mouse = NSEvent.mouseLocation
            let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
            if let visible = screen?.visibleFrame {
                panel.setFrameTopLeftPoint(CGPoint(x: visible.maxX - width - 6, y: visible.maxY - 2))
            }
            self.panel = panel
            model.onSize = { [weak self] size in
                DispatchQueue.main.async { self?.resize(content: size) }
            }
        }
        panel?.orderFrontRegardless()
        updateHover()
        if hoverTimer == nil {
            // Sample screen coordinates even when another app or the annotation overlay receives mouse events.
            let timer = Timer(timeInterval: 0.08, repeats: true) { [weak self] timer in
                guard let self else { timer.invalidate(); return }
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
        let shouldFade = model.phase == .recording && frame.contains(point) && !(nearSide && nearEnd)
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

    /// Fits the panel to its content, keeping its top-right corner where the user put it.
    private func resize(content: CGSize) {
        dispatchPrecondition(condition: .onQueue(.main))
        guard let panel, content.width > 0, content.height > 0 else { return }
        let width = (content.width + 2 * HUDView.margin).rounded(.up)
        let height = (content.height + 2 * HUDView.margin).rounded(.up)
        let frame = panel.frame
        guard abs(frame.height - height) > 0.5 || abs(frame.width - width) > 0.5 else { return }
        panel.setFrame(CGRect(x: frame.maxX - width, y: frame.maxY - height, width: width, height: height), display: true)
    }
}
