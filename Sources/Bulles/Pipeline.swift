import AppKit
import BullesCore
import Foundation

/// What happens after a recording stops: transcribe, attach the speech to the bubbles, write the files.
enum Pipeline {
    struct MissingKey: LocalizedError {
        let provider: SpeechProvider
        var errorDescription: String? { "Ajoute ta clé " + provider.name + " dans le menu de Bulles." }
    }

    static func transcribe(audio: URL, language: String, selection: SpeechSelection? = nil) async throws -> SpeechTranscript {
        let selection = selection ?? SpeechSelection(language: language)
        if selection.provider != .assemblyai {
            return try await FileSpeechStream.transcribe(file: audio, client: selection.client(), language: selection.language)
        }
        guard let key = KeyStore.key(for: .assemblyai) else { throw MissingKey(provider: .assemblyai) }
        let configuredBase = UserDefaults.recorder.string(forKey: "assemblyBase").flatMap(URL.init(string:))
        let client = configuredBase.map { AssemblyAI(key: key, base: $0) } ?? AssemblyAI(key: key)
        guard language == "auto" else {
            return try await client.transcribe(file: audio, language: language)
        }
        do {
            return try await client.transcribe(file: audio, language: nil)
        } catch AssemblyAI.Failure.api {
            // Detection fails on very short or nearly silent recordings: fall back to French.
            return try await client.transcribe(file: audio, language: "fr")
        }
    }

    static func apply(_ words: [Word], language: String? = nil, to session: inout Session) {
        let pieces = Segmenter.split(words: words, clicksMs: session.annotations.map(\.timeMs))
        session.language = language
        session.restStartMs = pieces.rest.first?.start
        session.rest = Segmenter.text(pieces.rest)
        for (i, words) in pieces.bubbles.enumerated() {
            session.annotations[i].speechStartMs = words.first?.start
            session.annotations[i].text = Segmenter.text(words)
        }
    }

    /// Writes `session.json` and `session.md` (which names its images by file name, so that the
    /// folder can be moved or sent as it is).
    /// - Returns: the Markdown for the clipboard, with absolute image paths.
    static func write(_ session: Session, to folder: URL) throws -> String {
        try persist(session, to: folder)
        return clip(of: session, in: folder).text
    }

    static func persist(_ session: Session, to folder: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(session).write(to: folder.appendingPathComponent("session.json"), options: .atomic)
        try markdown(session, in: folder)
            .write(to: folder.appendingPathComponent("session.md"), atomically: true, encoding: .utf8)
    }

    private static func markdown(_ session: Session, in folder: URL) -> String {
        let body = MarkdownExporter.render(session, folder: nil)
        let movie = folder.appendingPathComponent("ecran.mov")
        guard FileManager.default.fileExists(atPath: movie.path) else { return body }
        let link = "ecran.mov"
        return "[Lire la vidéo](\(link))\n\n" + body
    }

    /// What a session puts on the clipboard.
    struct Clip {
        /// Compact transcript referring to each attached image by filename.
        let text: String
        /// The same text formatted, for apps with rich text.
        let html: String?
        private let urls: [URL]
        var images: [URL] { urls.filter { FileManager.default.fileExists(atPath: $0.path) } }
        let folder: URL?
        init(text: String, html: String?, images: [URL], folder: URL? = nil) {
            self.text = text
            self.html = html
            self.urls = images
            self.folder = folder
        }
    }

    enum Part { case text, images }

    /// The session copied last: what the paste shortcut pastes.
    static private(set) var lastClip: Clip?

    static func clip(of session: Session, in folder: URL) -> Clip {
        var session = session
        for i in session.annotations.indices {
            if let name = session.annotations[i].screenshot,
               !FileManager.default.fileExists(atPath: folder.appendingPathComponent(name).path) {
                session.annotations[i].screenshot = nil
            }
        }
        let export = ClipboardExporter.render(session)
        return Clip(text: export.text, html: export.html,
             images: session.annotations.compactMap(\.screenshot).map { folder.appendingPathComponent($0) }, folder: folder)
    }

    /// A single rich clipboard item for clients that accept embedded image attachments.
    static func copySession(_ clip: Clip, to board: NSPasteboard = .general) -> Bool {
        let images = clip.images
        guard !images.isEmpty || !clip.text.isEmpty else { return false }
        if clip.text.isEmpty {
            board.clearContents()
            let written = board.writeObjects(images.map { $0 as NSURL })
            if written { lastClip = clip }
            return written
        }
        let item = NSPasteboardItem()
        item.setString(clip.text, forType: .string)
        var html = clip.html ?? HTMLExporter.escape(clip.text)
        let rich = NSMutableAttributedString(string: clip.text)
        for url in images {
            guard let data = try? Data(contentsOf: url) else { return false }
            let attachment = NSTextAttachment()
            let wrapper = FileWrapper(regularFileWithContents: data)
            wrapper.preferredFilename = url.lastPathComponent
            attachment.fileWrapper = wrapper
            rich.append(NSAttributedString(string: "\n"))
            rich.append(NSAttributedString(attachment: attachment))
            html += "<p><img alt=\"capture\" src=\"data:image/png;base64," + data.base64EncodedString() + "\"></p>"
        }
        item.setString(html, forType: .html)
        if !images.isEmpty, let rtfd = rich.rtfd(from: NSRange(location: 0, length: rich.length), documentAttributes: [:]) {
            item.setData(rtfd, forType: .rtfd)
        }
        board.clearContents()
        let written = board.writeObjects([item])
        if written { lastClip = clip }
        return written
    }

    /// Puts the text or the images of a session on the clipboard, never both: chat apps that find
    /// files there paste only the files and drop the text.
    static func copy(_ clip: Clip, _ part: Part, to pasteboard: NSPasteboard = .general) {
        let part: Part = part == .text && clip.text.isEmpty ? .images : part
        if part == .images && clip.images.isEmpty { return }
        lastClip = clip
        pasteboard.clearContents()
        switch part {
        case .text:
            let item = NSPasteboardItem()
            item.setString(clip.text, forType: .string)
            if let html = clip.html { item.setString(html, forType: .html) }
            pasteboard.writeObjects([item])
        case .images:
            pasteboard.writeObjects(clip.images.map { $0 as NSURL })
        }
    }
}
