import Foundation

public enum ClipboardExporter {
    public static func render(_ session: Session) -> (text: String, html: String) {
        func compact(_ text: String) -> String {
            text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        }

        var notes: [String] = []
        var hasImage = false
        for annotation in session.annotations {
            let speech = compact(annotation.text)
            let review = annotation.visualReview
            let targetAnnotation = review.map { result in session.annotations.first { $0.index == result.targetIndex } } ?? annotation
            let image = targetAnnotation?.screenshot.map { ($0 as NSString).lastPathComponent } ?? ""
            guard !speech.isEmpty || !image.isEmpty else { continue }
            hasImage = hasImage || !image.isEmpty
            let app = compact(targetAnnotation?.element?.app ?? "")
            let uncertainty = review != nil && targetAnnotation == nil ? "Capture incertaine" : ""
            let target = [review?.intent ?? "", image, app, uncertainty].filter { !$0.isEmpty }.joined(separator: " · ")
            notes.append([target, speech].filter { !$0.isEmpty }.joined(separator: " — "))
        }
        let rest = compact(session.rest)
        var paragraphs: [String] = []
        if !notes.isEmpty || !rest.isEmpty {
            var request = "Réponds à mes questions et applique les modifications que je demande."
            if hasImage { request += " Les noms d’image indiquent la capture associée à chaque remarque." }
            paragraphs.append(request)
        }
        if !notes.isEmpty { paragraphs.append(notes.map { "- " + $0 }.joined(separator: "\n")) }
        if !rest.isEmpty { paragraphs.append(rest) }
        if session.transcriptionError != nil { paragraphs.append("Transcription indisponible.") }
        if paragraphs.isEmpty { paragraphs.append("Aucune remarque enregistrée.") }

        let text = paragraphs.joined(separator: "\n\n")
        let html = "<meta charset=\"utf-8\">" + paragraphs.map {
            "<p>" + HTMLExporter.escape($0).replacingOccurrences(of: "\n", with: "<br>") + "</p>"
        }.joined()
        return (text, html)
    }
}
