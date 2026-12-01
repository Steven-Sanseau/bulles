import Foundation

/// How long the audio of a recording is kept once its text exists.
/// The audio is only needed to transcribe again; the text and the screenshots are the result.
public enum AudioRetention: String, CaseIterable {
    case none
    case day
    case week
    case always

    public static let fallback = AudioRetention.day

    public var title: String {
        switch self {
        case .none: return "Supprimer après la transcription"
        case .day: return "Garder 24 heures"
        case .week: return "Garder 7 jours"
        case .always: return "Toujours garder"
        }
    }

    /// - Parameter endedAt: when the recording stopped.
    public func isExpired(endedAt: Date, now: Date) -> Bool {
        switch self {
        case .none: return true
        case .day: return now.timeIntervalSince(endedAt) > 24 * 3600
        case .week: return now.timeIntervalSince(endedAt) > 7 * 24 * 3600
        case .always: return false
        }
    }
}
