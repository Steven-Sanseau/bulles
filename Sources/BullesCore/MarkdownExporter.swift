import Foundation

/// Renders a session as Markdown that can be pasted into any tool.
public enum MarkdownExporter {
    /// - Parameter folder: the session folder, to reference screenshots by absolute path so that a
    ///   coding agent can open them; nil to reference them by file name, for a file that travels
    ///   together with its images.
    public static func render(_ session: Session, folder: URL?) -> String {
        let date = DateFormatter()
        date.locale = Locale(identifier: "fr_FR")
        date.dateFormat = "d MMMM yyyy 'à' HH:mm"

        var out = "# Annotations vocales — \(date.string(from: session.startedAt)) (\(clock(session.durationMs)))\n"
        if let error = session.transcriptionError {
            out += "\n> Transcription indisponible : \(error)\n"
        }
        if session.annotations.isEmpty, !session.rest.isEmpty {
            out += "\n\(session.rest)\n"
        }
        for annotation in session.annotations {
            out += "\n## \(annotation.index) · \(heading(annotation.element)) (\(clock(annotation.timeMs)))\n"
            if !annotation.text.isEmpty {
                out += "\n\(annotation.text)\n"
            }
            if annotation.element != nil || annotation.screenshot != nil { out += "\n" }
            if let element = annotation.element {
                out += "- Application : \(element.app)"
                if let title = element.windowTitle, !title.isEmpty { out += " — \(title)" }
                out += "\n"
                if let url = element.url { out += "- Page : \(url)\n" }
                var line = "- Élément : `\(element.role)`"
                if let selector = element.selector { line += " `\(selector)`" }
                if let name = element.name, !name.isEmpty { line += " « \(name) »" }
                out += line + "\n"
                if let value = element.value, !value.isEmpty, value != element.name {
                    out += "- Contenu : \(value)\n"
                }
                if !element.path.isEmpty {
                    out += "- Chemin : `\(element.path.joined(separator: " > "))`\n"
                }
                if let f = element.frame {
                    out += "- Cadre à l'écran : x \(Int(f.x)), y \(Int(f.y)), \(Int(f.width)) × \(Int(f.height))\n"
                }
            }
            if let shot = annotation.screenshot {
                if let folder {
                    let path = folder.appendingPathComponent(shot).path
                    out += "- Capture : \(path)\n\n![Annotation \(annotation.index)](<\(path)>)\n"
                } else {
                    out += "\n![Annotation \(annotation.index)](\(shot))\n"
                }
            }
        }
        if !session.annotations.isEmpty, !session.rest.isEmpty {
            out += "\n## Sans élément\n\n\(session.rest)\n"
        }
        return out
    }

    public static func roleName(_ role: String) -> String {
        switch role {
        case "AXButton": return "Bouton"
        case "AXLink": return "Lien"
        case "AXTextField", "AXTextArea", "AXComboBox", "AXSearchField": return "Champ"
        case "AXStaticText": return "Texte"
        case "AXImage": return "Image"
        case "AXGroup": return "Bloc"
        case "AXHeading": return "Titre"
        case "AXCheckBox": return "Case à cocher"
        case "AXMenuItem": return "Élément de menu"
        case "AXRow", "AXCell": return "Ligne"
        case "AXWebArea": return "Page"
        case "AXWindow": return "Fenêtre"
        default: return role.hasPrefix("AX") ? String(role.dropFirst(2)) : role
        }
    }

    public static func heading(_ element: ElementInfo?) -> String {
        guard let element else { return "Point à l'écran" }
        var s = roleName(element.role)
        if let name = element.name, !name.isEmpty {
            s += " « \(name.prefix(60)) »"
        } else if let selector = element.shortSelector {
            s += " `\(selector)`"
        }
        return s + " — \(element.app)"
    }

    public static func clock(_ ms: Int) -> String {
        let seconds = ms / 1000
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}
