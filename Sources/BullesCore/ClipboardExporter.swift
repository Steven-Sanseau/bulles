import Foundation

/// The screenshots are pasted as separate attachments. Use their filenames to
/// associate each spoken remark with its image in both clipboard formats.
public enum ClipboardExporter {
    public static func render(_ session: Session, movie: URL?) -> (text: String, html: String) {
        var lines: [String] = []
        if let error = session.transcriptionError {
            lines.append("Transcription indisponible : \(error)")
        }
        for annotation in session.annotations {
            var reference = MarkdownExporter.clock(annotation.timeMs)
            if let image = annotation.screenshot { reference += " · " + image }
            lines.append(annotation.text.isEmpty ? reference : reference + " — " + annotation.text)
        }
        if !session.rest.isEmpty { lines.append(session.rest) }
        var html = "<meta charset=\"utf-8\">" + lines.map {
            "<p>" + HTMLExporter.escape($0).replacingOccurrences(of: "\n", with: "<br>") + "</p>"
        }.joined()
        if let movie {
            lines.append("Vidéo : " + movie.absoluteString)
            html += "<p><a href=\"" + HTMLExporter.escape(movie.absoluteString) + "\">Vidéo</a></p>"
        }
        return (lines.joined(separator: "\n"), html)
    }
}
