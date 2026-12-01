import BullesCore
import Foundation

/// Reads the sessions saved on disk, most recent first.
enum SessionStore {
    static let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Bulles")

    static var audioRetention: AudioRetention {
        UserDefaults.standard.string(forKey: "audioRetention").flatMap(AudioRetention.init(rawValue:)) ?? .fallback
    }

    /// Deletes the audio of the recordings whose text exists and whose audio is older than the
    /// retention allows. A recording without text, or whose transcription failed, keeps its audio:
    /// it is then all that is left of it.
    /// - Returns: the number of audio files deleted and their size in bytes.
    @discardableResult
    static func cleanAudio(in root: URL = root, retention: AudioRetention = audioRetention, now: Date = Date()) -> (files: Int, bytes: Int) {
        let folders = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        var files = 0
        var bytes = 0
        for folder in folders {
            let audio = folder.appendingPathComponent("audio.wav")
            guard let session = load(folder), session.transcriptionError == nil,
                  let size = try? audio.resourceValues(forKeys: [.fileSizeKey]).fileSize else { continue }
            let endedAt = session.startedAt.addingTimeInterval(Double(session.durationMs) / 1000)
            guard retention.isExpired(endedAt: endedAt, now: now), (try? FileManager.default.removeItem(at: audio)) != nil else { continue }
            files += 1
            bytes += size
        }
        return (files, bytes)
    }

    /// Size on disk of everything under a folder, in bytes.
    static func size(of folder: URL) -> Int {
        guard let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var total = 0
        for case let file as URL in files {
            total += (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        }
        return total
    }

    static func load(_ folder: URL) -> Session? {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("session.json")) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(Session.self, from: data)
    }

    /// Session folders are named by date, so sorting their names sorts them by time.
    /// Folders without a readable `session.json`, such as an interrupted recording, are skipped.
    static func recent(in root: URL, limit: Int) -> [(folder: URL, session: Session)] {
        let folders = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        var result: [(folder: URL, session: Session)] = []
        for folder in folders.sorted(by: { $0.lastPathComponent > $1.lastPathComponent }) {
            guard let session = load(folder) else { continue }
            result.append((folder, session))
            if result.count == limit { break }
        }
        return result
    }

    static func dateText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "fr_FR")
        formatter.dateFormat = Calendar.current.isDateInToday(date) ? "'Aujourd''hui' HH:mm" : "d MMM HH:mm"
        return formatter.string(from: date)
    }

    /// One line for the menu: when, how long, how many bubbles, and the first words.
    static func title(of session: Session) -> String {
        let seconds = session.durationMs / 1000
        var title = dateText(session.startedAt) + String(format: "  ·  %d:%02d", seconds / 60, seconds % 60)
        let bubbles = session.annotations.count
        if bubbles > 0 { title += "  ·  \(bubbles) bulle\(bubbles > 1 ? "s" : "")" }
        let preview = session.preview
        if !preview.isEmpty { title += "  —  " + preview.prefix(42) + (preview.count > 42 ? "…" : "") }
        return title
    }
}
