@preconcurrency import AppKit
import BullesCore
import SwiftUI

/// The saved recordings, for the window that lists them.
final class SessionsModel: ObservableObject {
    struct Entry: Identifiable {
        let folder: URL
        let session: Session
        var id: String { folder.lastPathComponent }
    }

    @Published var entries: [Entry] = []
    @Published var selection: String?
    /// Short confirmation shown after a copy.
    @Published var notice: String?
    @Published var problem: String?
    /// Size on disk of all the recordings, in bytes.
    @Published var diskUsage = 0

    /// Called when the text of a session went on the clipboard.
    var onTextCopied: (Pipeline.Clip) -> Void = { _ in }

    private let root: URL

    init(root: URL) {
        self.root = root
    }

    var selected: Entry? {
        entries.first { $0.id == selection }
    }

    func reload(select folder: URL? = nil) {
        entries = SessionStore.recent(in: root, limit: 300).map { Entry(folder: $0.folder, session: $0.session) }
        diskUsage = SessionStore.size(of: root)
        if let folder { selection = folder.lastPathComponent }
        if selected == nil { selection = entries.first?.id }
    }

    /// Moves the recording's folder (audio, screenshots, text) to the Trash, where it can be recovered.
    /// - Returns: where the folder went.
    @discardableResult
    func delete(_ entry: Entry) -> URL? {
        var trashed: NSURL?
        do {
            try FileManager.default.trashItem(at: entry.folder, resultingItemURL: &trashed)
        } catch {
            problem = "Suppression impossible : \(error.localizedDescription)"
            return nil
        }
        problem = nil
        let position = entries.firstIndex { $0.id == entry.id } ?? 0
        reload()
        // Stay at the same place in the list.
        if !entries.isEmpty { selection = entries[min(position, entries.count - 1)].id }
        return trashed as URL?
    }

    func copy(_ entry: Entry, _ part: Pipeline.Part) {
        let clip = Pipeline.clip(of: entry.session, in: entry.folder)
        Pipeline.copy(clip, part)
        if part == .text { onTextCopied(clip) }
        let count = clip.images.count
        let text = part == .text ? "Texte copié" : "\(count) image\(count > 1 ? "s copiées" : " copiée")"
        problem = nil
        notice = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            if self?.notice == text { self?.notice = nil }
        }
    }
}

struct SessionsView: View {
    @ObservedObject var model: SessionsModel

    var body: some View {
        HStack(spacing: 0) {
            List(model.entries, selection: $model.selection) { entry in
                row(entry)
            }
            .listStyle(.sidebar)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                let count = model.entries.count
                Text("\(count) enregistrement\(count > 1 ? "s" : "")  ·  " + ByteCountFormatter.string(fromByteCount: Int64(model.diskUsage), countStyle: .file))
                    .font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16).padding(.vertical, 8)
                    .background(.bar)
                    .help("Espace occupé par le texte, les captures et l'audio encore conservé")
            }
            .frame(width: 270)
            Divider()
            if let entry = model.selected {
                SessionDetail(entry: entry, model: model).id(entry.id)
            } else {
                Text("Aucun enregistrement pour l'instant.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private func row(_ entry: SessionsModel.Entry) -> some View {
        let session = entry.session
        let seconds = session.durationMs / 1000
        let bubbles = session.annotations.count
        return VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(SessionStore.dateText(session.startedAt)).font(.system(size: 13, weight: .semibold))
                Spacer()
                Text(String(format: "%d:%02d", seconds / 60, seconds % 60))
                    .font(.caption).monospacedDigit().foregroundStyle(.secondary)
            }
            if bubbles > 0 {
                Text("\(bubbles) bulle\(bubbles > 1 ? "s" : "")").font(.caption).foregroundStyle(.secondary)
            }
            if !session.preview.isEmpty {
                Text(session.preview).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
        }
        .padding(.vertical, 3)
    }
}

struct SessionDetail: View {
    let entry: SessionsModel.Entry
    @ObservedObject var model: SessionsModel
    @State private var images: [Int: NSImage] = [:]
    @State private var confirmingDelete = false

    private static let accent = Color(red: 1.0, green: 0.35, blue: 0.2)

    var body: some View {
        let session = entry.session
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(SessionStore.dateText(session.startedAt)).font(.title3.weight(.semibold))
                    Text(subtitle).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if let problem = model.problem {
                    Label(problem, systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.orange)
                } else if let notice = model.notice {
                    Label(notice, systemImage: "checkmark.circle.fill").font(.caption).foregroundStyle(.green)
                }
                Button("Copier le prompt") { model.copy(entry, .text) }
                    .buttonStyle(.borderedProminent)
                    .help("Le texte mis en forme. Quand tu le colles, les images suivent.")
                Button("Copier les images") { model.copy(entry, .images) }
                    .disabled(session.annotations.allSatisfy { $0.screenshot == nil })
                    .help("Les captures seules, pour les coller après le texte")
                Button { NSWorkspace.shared.activateFileViewerSelecting([entry.folder]) } label: { Image(systemName: "folder") }
                    .help("Afficher le dossier dans le Finder")
                Button { confirmingDelete = true } label: { Image(systemName: "trash") }
                    .help("Supprimer cet enregistrement")
                    .confirmationDialog("Supprimer cet enregistrement ?", isPresented: $confirmingDelete) {
                        Button("Mettre à la corbeille", role: .destructive) { model.delete(entry) }
                        Button("Annuler", role: .cancel) {}
                    } message: {
                        Text("Le texte, l'audio et les captures vont dans la corbeille.")
                    }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let error = session.transcriptionError {
                        Label("Transcription indisponible : \(error)", systemImage: "exclamationmark.triangle.fill")
                            .font(.callout).foregroundStyle(.orange)
                    }
                    ForEach(session.annotations, id: \.index) { card($0) }
                    if !session.rest.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            if !session.annotations.isEmpty {
                                Text("SANS ÉLÉMENT").font(.system(size: 10, weight: .semibold)).kerning(0.6).foregroundStyle(.tertiary)
                            }
                            Text(session.rest).font(.system(size: 14)).textSelection(.enabled)
                        }
                    }
                    if session.annotations.isEmpty, session.rest.isEmpty, session.transcriptionError == nil {
                        Text("Rien n'a été dit pendant cet enregistrement.").foregroundStyle(.secondary)
                    }
                }
                .padding(20)
                .frame(maxWidth: 760, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .task(id: entry.id) { await loadImages() }
    }

    private var subtitle: String {
        let seconds = entry.session.durationMs / 1000
        let bubbles = entry.session.annotations.count
        var text = String(format: "%d:%02d", seconds / 60, seconds % 60)
        if bubbles > 0 { text += "  ·  \(bubbles) bulle\(bubbles > 1 ? "s" : "")" }
        return text
    }

    private func card(_ annotation: Annotation) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("\(annotation.index)").font(.system(size: 12, weight: .bold)).foregroundStyle(.white)
                    .frame(width: 22, height: 22).background(Circle().fill(Self.accent))
                Text(MarkdownExporter.heading(annotation.element).replacingOccurrences(of: "`", with: ""))
                    .font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Spacer()
                Text(MarkdownExporter.clock(annotation.timeMs)).font(.caption).monospacedDigit().foregroundStyle(.secondary)
            }
            if !annotation.text.isEmpty {
                Text(annotation.text).font(.system(size: 14)).textSelection(.enabled)
            }
            if let shot = annotation.screenshot {
                if let image = images[annotation.index] {
                    Image(nsImage: image).resizable().aspectRatio(contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .onTapGesture { NSWorkspace.shared.open(entry.folder.appendingPathComponent(shot)) }
                        .help("Cliquer pour ouvrir la capture")
                } else {
                    RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.quaternary).frame(height: 120)
                }
            }
            if let element = annotation.element {
                VStack(alignment: .leading, spacing: 2) {
                    if let selector = element.selector {
                        Text(selector).font(.system(size: 11, design: .monospaced)).lineLimit(2).truncationMode(.middle)
                    }
                    if let url = element.url {
                        Text(url).font(.system(size: 11)).lineLimit(1).truncationMode(.middle)
                    }
                }
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.quaternary.opacity(0.5)))
    }

    /// The screenshots are large: decode their previews off the main thread, one by one.
    private func loadImages() async {
        for annotation in entry.session.annotations {
            guard let shot = annotation.screenshot else { continue }
            let url = entry.folder.appendingPathComponent(shot)
            let image = await Task.detached(priority: .userInitiated) { HUDModel.thumbnail(url, maxPixels: 1600) }.value
            if Task.isCancelled { return }
            if let image { images[annotation.index] = image }
        }
    }
}

final class SessionsWindowController {
    let model: SessionsModel
    private var window: NSWindow?

    init(root: URL) {
        model = SessionsModel(root: root)
    }

    var isVisible: Bool { window?.isVisible ?? false }
    var frame: CGRect { window?.frame ?? .zero }

    func show(selecting folder: URL? = nil) {
        if window == nil {
            // The window keeps the size the user gives it: the content never resizes it.
            let host = NSHostingView(rootView: SessionsView(model: model))
            host.sizingOptions = []
            let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 920, height: 620),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            window.title = "Enregistrements"
            window.contentView = host
            window.contentMinSize = NSSize(width: 720, height: 420)
            window.isReleasedWhenClosed = false
            window.center()
            window.setFrameAutosaveName("BullesSessions")
            self.window = window
        }
        model.reload(select: folder)
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        // Opened from the floating panel, the app is not always allowed to come forward: the window must anyway.
        window?.orderFrontRegardless()
    }
}
