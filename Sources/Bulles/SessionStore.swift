import BullesCore
import Foundation

/// Reads the sessions saved on disk, most recent first.
enum SessionStore {
    static let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Bulles")

    static var audioRetention: AudioRetention {
        UserDefaults.recorder.string(forKey: "audioRetention").flatMap(AudioRetention.init(rawValue:)) ?? .fallback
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
        for folder in folders where isSessionFolder(folder) {
            let audio = folder.appendingPathComponent("audio.wav")
            guard let session = load(folder), session.transcriptionError == nil,
                  isRegularFile(audio), let size = try? audio.resourceValues(forKeys: [.fileSizeKey]).fileSize else { continue }
            let endedAt = session.startedAt.addingTimeInterval(Double(session.durationMs) / 1000)
            guard retention.isExpired(endedAt: endedAt, now: now), (try? FileManager.default.removeItem(at: audio)) != nil else { continue }
            files += 1
            bytes += size
        }
        return (files, bytes)
    }

    /// An explicit purge includes failed transcriptions. Only finished session folders have session.json.
    static func purgeMedia(in root: URL = root) {
        let fm = FileManager.default
        for folder in (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [] where isSessionFolder(folder) {
            let audio = folder.appendingPathComponent("audio.wav")
            if isRegularFile(audio), isRegularFile(folder.appendingPathComponent("session.json")), load(folder) != nil {
                try? fm.trashItem(at: audio, resultingItemURL: nil)
            }
        }
        cleanImages(in: root, retention: .none)
    }

    static var imageRetention: AudioRetention {
        UserDefaults.recorder.string(forKey: "imageRetention").flatMap(AudioRetention.init(rawValue:)) ?? .week
    }

    private static func isSessionFolder(_ folder: URL) -> Bool {
        let info = try? folder.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        return info?.isDirectory == true && info?.isSymbolicLink == false
    }

    private static func isRegularFile(_ file: URL) -> Bool {
        let info = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        return info?.isRegularFile == true && info?.isSymbolicLink == false
    }

    static let maintenance = DispatchQueue(label: "app.bulles.retention", qos: .utility)
    // Accessed only on the serial maintenance queue.
    private static var cleanupScheduled = false
    static func scheduleCleanup() {
        maintenance.async {
            guard !cleanupScheduled else { return }
            cleanupScheduled = true
            maintenance.asyncAfter(deadline: .now() + 1) {
                cleanupScheduled = false
                cleanAudio()
                cleanImages()
            }
        }
    }

    @discardableResult
    static func cleanImages(in root: URL = root, retention: AudioRetention = imageRetention,
                            now: Date = Date()) -> Int {
        guard retention != .always else { return 0 }
        let fm = FileManager.default
        let folders = (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        var removed = 0
        for folder in folders where isSessionFolder(folder) {
            guard isRegularFile(folder.appendingPathComponent("session.json")), var session = load(folder),
                  retention.isExpired(endedAt: session.startedAt.addingTimeInterval(Double(session.durationMs) / 1000), now: now)
            else { continue }
            var changed = false
            for i in session.annotations.indices {
                guard let name = session.annotations[i].screenshot,
                      name.range(of: #"^[0-9]+\.png$"#, options: .regularExpression) != nil else { continue }
                let file = folder.appendingPathComponent(name)
                if fm.fileExists(atPath: file.path) {
                    guard isRegularFile(file), (try? fm.trashItem(at: file, resultingItemURL: nil)) != nil else { continue }
                    removed += 1
                }
                session.annotations[i].screenshot = nil
                changed = true
            }
            if changed { _ = try? Pipeline.write(session, to: folder) }
        }
        return removed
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
        formatter.locale = Locale(identifier: InterfaceLanguage.code)
        formatter.doesRelativeDateFormatting = true
        formatter.dateStyle = .short
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }

    /// One line for the menu: when, how long, how many bubbles, and the first words.
    static func title(of session: Session) -> String {
        let seconds = session.durationMs / 1000
        var title = dateText(session.startedAt) + String(format: "  ·  %d:%02d", seconds / 60, seconds % 60)
        let bubbles = session.annotations.count
        if bubbles > 0 { title += "  ·  ◉ \(bubbles)" }
        let preview = session.preview
        if !preview.isEmpty { title += "  —  " + preview.prefix(42) + (preview.count > 42 ? "…" : "") }
        return title
    }
}
