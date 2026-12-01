import Foundation

/// Renders a session as formatted text (HTML) for the clipboard, so that apps with rich text
/// show real titles, lists and links. It carries the same content as the Markdown version.
public enum HTMLExporter {
    public static func render(_ session: Session) -> String {
        let date = DateFormatter()
        date.locale = Locale(identifier: "fr_FR")
        date.dateFormat = "d MMMM yyyy 'à' HH:mm"

        var out = "<meta charset=\"utf-8\">"
        out += "<h1>Annotations vocales — \(escape(date.string(from: session.startedAt))) (\(MarkdownExporter.clock(session.durationMs)))</h1>"
        if let error = session.transcriptionError {
            out += "<p><em>Transcription indisponible : \(escape(error))</em></p>"
        }
        if session.annotations.isEmpty, !session.rest.isEmpty {
            out += "<p>\(escape(session.rest))</p>"
        }
        for annotation in session.annotations {
            let title = "\(annotation.index) · \(MarkdownExporter.heading(annotation.element)) (\(MarkdownExporter.clock(annotation.timeMs)))"
            out += "<h2>\(code(title))</h2>"
            if !annotation.text.isEmpty { out += "<p>\(escape(annotation.text))</p>" }

            var items: [String] = []
            if let element = annotation.element {
                var app = "Application : \(escape(element.app))"
                if let window = element.windowTitle, !window.isEmpty { app += " — \(escape(window))" }
                items.append(app)
                if let url = element.url { items.append("Page : <a href=\"\(escape(url))\">\(escape(url))</a>") }
                var line = "Élément : <code>\(escape(element.role))</code>"
                if let selector = element.selector { line += " <code>\(escape(selector))</code>" }
                if let name = element.name, !name.isEmpty { line += " « \(escape(name)) »" }
                items.append(line)
                if let value = element.value, !value.isEmpty, value != element.name { items.append("Contenu : \(escape(value))") }
                if !element.path.isEmpty { items.append("Chemin : <code>\(escape(element.path.joined(separator: " > ")))</code>") }
                if let f = element.frame {
                    items.append("Cadre à l'écran : x \(Int(f.x)), y \(Int(f.y)), \(Int(f.width)) × \(Int(f.height))")
                }
            }
            if let shot = annotation.screenshot { items.append("Capture : \(escape(shot))") }
            if !items.isEmpty { out += "<ul>" + items.map { "<li>\($0)</li>" }.joined() + "</ul>" }
        }
        if !session.annotations.isEmpty, !session.rest.isEmpty {
            out += "<h2>Sans élément</h2><p>\(escape(session.rest))</p>"
        }
        return out
    }

    static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    /// Escapes the text and turns `backtick spans` into code.
    static func code(_ text: String) -> String {
        let parts = text.components(separatedBy: "`")
        guard parts.count % 2 == 1 else { return escape(text) }
        return parts.enumerated().map { $0.offset % 2 == 1 ? "<code>\(escape($0.element))</code>" : escape($0.element) }.joined()
    }
}
