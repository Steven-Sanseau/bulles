import AppKit
import BullesCore
import Foundation

/// What happens after a recording stops: transcribe, attach the speech to the bubbles, write the files.
enum Pipeline {
    struct MissingKey: LocalizedError {
        var errorDescription: String? { "Clé AssemblyAI introuvable. Ajoute-la depuis le menu « Clé AssemblyAI… »." }
    }

    /// - Parameter language: "auto", or a language code such as "fr".
    static func transcribe(audio: URL, language: String) async throws -> AssemblyAI.Transcript {
        guard let key = KeyStore.key() else { throw MissingKey() }
        var client = AssemblyAI(key: key)
        if let base = UserDefaults.standard.string(forKey: "assemblyBase").flatMap(URL.init(string:)) {
            client = AssemblyAI(key: key, base: base)
        }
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
        session.rest = Segmenter.text(pieces.rest)
        for (i, words) in pieces.bubbles.enumerated() {
            session.annotations[i].text = Segmenter.text(words)
        }
    }

    /// Writes `session.json` and `session.md` (which names its images by file name, so that the
    /// folder can be moved or sent as it is).
    /// - Returns: the Markdown for the clipboard, with absolute image paths.
    static func write(_ session: Session, to folder: URL) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(session).write(to: folder.appendingPathComponent("session.json"))
        try markdown(session, in: folder, portable: true)
            .write(to: folder.appendingPathComponent("session.md"), atomically: true, encoding: .utf8)
        return markdown(session, in: folder, portable: false)
    }

    private static func markdown(_ session: Session, in folder: URL, portable: Bool) -> String {
        let body = MarkdownExporter.render(session, folder: portable ? nil : folder)
        let movie = folder.appendingPathComponent("ecran.mov")
        guard FileManager.default.fileExists(atPath: movie.path) else { return body }
        let link = portable ? "ecran.mov" : movie.absoluteString
        return "[Lire la vidéo](\(link))\n\n" + body
    }

    /// What a session puts on the clipboard.
    struct Clip {
        /// Markdown, with the absolute path of each screenshot.
        let text: String
        /// The same text formatted, for apps with rich text.
        let html: String?
        let images: [URL]
    }

    enum Part { case text, images }

    /// The session copied last: what the paste shortcut pastes.
    static private(set) var lastClip: Clip?

    static func clip(of session: Session, in folder: URL) -> Clip {
        let movie = folder.appendingPathComponent("ecran.mov")
        let link = FileManager.default.fileExists(atPath: movie.path) ? "<p><a href=\"\(movie.absoluteString)\">Lire la vidéo</a></p>" : ""
        return Clip(text: markdown(session, in: folder, portable: false), html: HTMLExporter.render(session) + link,
             images: session.annotations.compactMap(\.screenshot).map { folder.appendingPathComponent($0) })
    }

    /// Puts the text or the images of a session on the clipboard, never both: chat apps that find
    /// files there paste only the files and drop the text.
    static func copy(_ clip: Clip, _ part: Part, to pasteboard: NSPasteboard = .general) {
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
