import Foundation

enum InterfaceLanguage {
    static let preferences = UserDefaults(suiteName: "app.bulles.interface")!
    static let choices = [("fr", "Français"), ("en", "English"), ("es", "Español"), ("de", "Deutsch"),
                          ("pt", "Português"), ("zh-Hans", "简体中文"), ("hi", "हिन्दी"), ("ar", "العربية")]
    static var code: String {
        if let choice = preferences.string(forKey: "language"), choices.contains(where: { $0.0 == choice }) { return choice }
        for language in Locale.preferredLanguages {
            let base = language.split(separator: "-").first.map(String.init)
            if base == "zh" { return "zh-Hans" }
            if let base, choices.contains(where: { $0.0 == base }) { return base }
        }
        return "en"
    }
    private static let rows: [String: [Substring]] = {
        guard let file = Bundle.main.url(forResource: "Interface", withExtension: "tsv"),
              let table = try? String(contentsOf: file, encoding: .utf8) else { return [:] }
        return Dictionary(uniqueKeysWithValues: table.split(separator: "\n").map {
            let row = $0.split(separator: "\t", omittingEmptySubsequences: false)
            return (String(row[0]), row)
        })
    }()
    static func text(_ source: String) -> String {
        let key = source.trimmingCharacters(in: .whitespaces)
        guard let row = rows[key], let index = rows["fr"]?.firstIndex(of: Substring(code)), index < row.count,
              let range = source.range(of: key) else { return source }
        return source.replacingCharacters(in: range, with: row[index])
    }
}
