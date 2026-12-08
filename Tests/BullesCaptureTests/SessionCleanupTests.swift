import XCTest
@testable import Bulles

final class SessionCleanupTests: XCTestCase {
    func testRetentionProtectsActiveRecentAndUnrelatedFolders() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        func folder(_ name: String) throws -> URL {
            let url = root.appendingPathComponent(name)
            try fm.createDirectory(at: url, withIntermediateDirectories: true)
            try Data().write(to: url.appendingPathComponent("ecran.mov"))
            return url
        }
        let old = try folder("2020-01-01_10-00-00")
        let recent = try folder("2020-01-10_10-00-00-123")
        let active = try folder("2020-01-01_10-00-01")
        let unrelated = try folder("Documents")
        let lock = try XCTUnwrap(SessionFolderLock(active))
        defer { withExtendedLifetime(lock) {} }
        let date = try XCTUnwrap(ISO8601DateFormatter().date(from: "2020-01-11T12:00:00Z"))
        let folders = SessionStore.historyFolders(in: root)
        try SessionStore.trashSessions(folders, olderThan: .always, now: date)
        XCTAssertTrue(fm.fileExists(atPath: old.path))
        try SessionStore.trashSessions(folders, olderThan: .week, now: date)
        XCTAssertFalse(fm.fileExists(atPath: old.path))
        XCTAssertTrue(fm.fileExists(atPath: recent.path))
        XCTAssertTrue(fm.fileExists(atPath: active.path))
        try SessionStore.trashSessions(SessionStore.historyFolders(in: root))
        XCTAssertFalse(fm.fileExists(atPath: recent.path))
        XCTAssertTrue(fm.fileExists(atPath: active.path))
        XCTAssertTrue(fm.fileExists(atPath: unrelated.path))
    }
}
