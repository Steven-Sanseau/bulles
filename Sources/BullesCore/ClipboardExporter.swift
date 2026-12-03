import Foundation

public enum ClipboardExporter {
    public static func render(_ session: Session) -> (text: String, html: String) {
        var blocks: [(file: String?, speech: String)] = []
        for note in session.annotations {
            let speech = note.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !speech.isEmpty else { continue }
            let target = note.visualReview.map { review in
                session.annotations.first { $0.index == review.targetIndex }
            } ?? note
            blocks.append((target?.screenshot.map { ($0 as NSString).lastPathComponent }, speech))
        }
        let rest = session.rest.trimmingCharacters(in: .whitespacesAndNewlines)
        if !rest.isEmpty { blocks.append((nil, rest)) }
        guard !blocks.isEmpty else { return ("", "") }

        let text = blocks.map { block in
            if let file = block.file { return "[\(file)]\n" + block.speech }
            return block.speech
        }.joined(separator: "\n\n")
        let html = blocks.map { block in
            let heading = block.file.map { "<strong>" + HTMLExporter.escape($0) + "</strong><br>" } ?? ""
            return "<p>" + heading + HTMLExporter.escape(block.speech).replacingOccurrences(of: "\n", with: "<br>") + "</p>"
        }.joined()
        return (text, "<meta charset=\"utf-8\">" + html)
    }
}
