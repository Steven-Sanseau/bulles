@preconcurrency import AppKit
import BullesCore
import Combine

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
        let text = part == .text ? InterfaceLanguage.text("Texte copié") : "\(count) image\(count > 1 ? "s copiées" : " copiée")"
        problem = nil
        notice = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            if self?.notice == text { self?.notice = nil }
        }
    }
}

enum StudioWindow {
    static func show() {
        if Bundle.main.bundleIdentifier == "app.bulles.Studio" {
            NSApp.windows.first { $0.identifier?.rawValue == "RocStudioWindow" }?.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let outer = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let sibling = Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("Bulles Studio.app")
        guard let url = [outer, sibling].first(where: { Bundle(url: $0)?.bundleIdentifier == "app.bulles.Studio" })
                ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: "app.bulles.Studio") else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }
}
