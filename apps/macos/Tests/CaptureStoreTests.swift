import XCTest
@testable import NotBoringScreenshot

final class CaptureStoreTests: XCTestCase {
    private var root: URL!
    private var store: CaptureStore!
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUp() {
        super.setUp()
        root = FileManager.default.temporaryDirectory.appendingPathComponent("CaptureStoreTests-\(UUID().uuidString)")
        store = CaptureStore(root: root)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
        super.tearDown()
    }

    private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    private func makeFile(age: TimeInterval) throws -> URL {
        let url = store.newFileURL(id: UUID())
        try Data([1, 2, 3]).write(to: url)
        let date = now.addingTimeInterval(-age)
        try FileManager.default.setAttributes([.modificationDate: date, .creationDate: date], ofItemAtPath: url.path)
        return url
    }

    func testNewFileURLIsUUIDPNGInsideRootAndCreatesRoot() {
        let id = UUID()
        let url = store.newFileURL(id: id)
        XCTAssertEqual(url.lastPathComponent, "\(id.uuidString).png")
        XCTAssertEqual(url.deletingLastPathComponent().standardizedFileURL.path, root.standardizedFileURL.path)
        XCTAssertTrue(exists(root))
    }

    func testPurgeRemovesOnlyFilesOlderThanAge() throws {   // one file dated 25h ago, one 1h ago
        let old = try makeFile(age: 25 * 3600)
        let recent = try makeFile(age: 3600)
        XCTAssertEqual(try store.purge(olderThan: 24 * 3600, now: now), 1)
        XCTAssertFalse(exists(old)); XCTAssertTrue(exists(recent))
    }

    func testPurgeOnMissingRootReturnsZero() {
        XCTAssertEqual(try store.purge(olderThan: 1, now: now), 0)
    }

    // MARK: Drag copies

    private func makeCaptureFile() throws -> URL {
        let url = store.newFileURL(id: UUID())
        try Data([9, 9, 9]).write(to: url)
        return url
    }

    func testDragCopyUsesReadableNameInsideTheCacheRoot() throws {
        let id = UUID()
        let copy = try store.dragCopy(of: try makeCaptureFile(), id: id, name: "Screenshot 2026-12-22 at 10.30.15.png")
        XCTAssertEqual(copy.lastPathComponent, "Screenshot 2026-12-22 at 10.30.15.png")
        XCTAssertTrue(copy.standardizedFileURL.path.hasPrefix(root.standardizedFileURL.path + "/"))
        XCTAssertEqual(try Data(contentsOf: copy), Data([9, 9, 9]))
    }

    func testDragCopyReplacesAnEarlierCopy() throws {
        let id = UUID(), file = try makeCaptureFile()
        _ = try store.dragCopy(of: file, id: id, name: "a.png")
        try Data([1]).write(to: file)
        let copy = try store.dragCopy(of: file, id: id, name: "a.png")
        XCTAssertEqual(try Data(contentsOf: copy), Data([1]))
    }

    func testRemoveDragCopiesDeletesTheCapturesFolderOnly() throws {
        let a = UUID(), b = UUID(), file = try makeCaptureFile()
        let copyA = try store.dragCopy(of: file, id: a, name: "a.png")
        let copyB = try store.dragCopy(of: file, id: b, name: "b.png")
        store.removeDragCopies(id: a)
        XCTAssertFalse(exists(copyA)); XCTAssertFalse(exists(copyA.deletingLastPathComponent()))
        XCTAssertTrue(exists(copyB)); XCTAssertTrue(exists(file))
    }

    func testRemoveDragCopiesWithoutCopiesIsHarmless() {
        store.removeDragCopies(id: UUID())
    }

    func testPurgeAlsoRemovesOldDragCopies() throws {
        let file = try makeCaptureFile()
        let old = try store.dragCopy(of: file, id: UUID(), name: "old.png")
        let recent = try store.dragCopy(of: file, id: UUID(), name: "recent.png")
        let oldDate = now.addingTimeInterval(-25 * 3600), recentDate = now.addingTimeInterval(-3600)
        try FileManager.default.setAttributes([.modificationDate: oldDate], ofItemAtPath: old.path)
        try FileManager.default.setAttributes([.modificationDate: recentDate], ofItemAtPath: recent.path)
        try FileManager.default.setAttributes([.modificationDate: recentDate], ofItemAtPath: file.path)
        XCTAssertEqual(try store.purge(olderThan: 24 * 3600, now: now), 1)
        XCTAssertFalse(exists(old)); XCTAssertFalse(exists(old.deletingLastPathComponent()))
        XCTAssertTrue(exists(recent)); XCTAssertTrue(exists(file))
    }
}
