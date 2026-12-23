import XCTest
@testable import NotBoringScreenshot

@MainActor
final class DragCopyJanitorTests: XCTestCase {
    private var root: URL!
    private var store: CaptureStore!
    private var scheduled: [(delay: TimeInterval, work: @MainActor @Sendable () -> Void)] = []
    private var janitor: DragCopyJanitor!
    private var capture: Capture!

    override func setUp() async throws {
        root = try makeTempFolder("DragCopyJanitorTests")
        store = CaptureStore(root: root)
        scheduled = []
        janitor = DragCopyJanitor(store: store, delay: 60) { [unowned self] delay, work in scheduled.append((delay, work)) }
        let id = UUID()
        let file = store.newFileURL(id: id)
        try Data([1, 2]).write(to: file)
        capture = Capture(id: id, fileURL: file, pixelSize: CGSize(width: 2, height: 1), scale: 1, kind: .fullscreen,
                          screenRect: nil, displayID: 1, createdAt: Date(), savedURL: nil)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    func testCopyKeepsTheReadableName() throws {
        let url = try XCTUnwrap(janitor.copy(capture, name: "Screenshot 2026-12-22 at 10.30.15.png"))
        XCTAssertEqual(url.lastPathComponent, "Screenshot 2026-12-22 at 10.30.15.png")
        XCTAssertTrue(exists(url))
    }

    func testCancelledDragRemovesCopyAtOnce() throws {
        let url = try XCTUnwrap(janitor.copy(capture, name: "a.png"))
        janitor.dragEnded(capture.id, succeeded: false)
        XCTAssertFalse(exists(url)); XCTAssertTrue(scheduled.isEmpty)
    }

    func testSuccessfulDragRemovesCopyAfterTheDelay() throws {
        let url = try XCTUnwrap(janitor.copy(capture, name: "a.png"))
        janitor.dragEnded(capture.id, succeeded: true)
        janitor.captureClosed(capture.id)                 // the thumbnail closes right after a drag
        XCTAssertTrue(exists(url), "the receiving app may still be reading it")
        XCTAssertEqual(scheduled.map(\.delay), [60])
        scheduled[0].work()
        XCTAssertFalse(exists(url))
    }

    func testClosingRemovesCopyWhenNoDragIsPending() throws {
        let url = try XCTUnwrap(janitor.copy(capture, name: "a.png"))
        janitor.captureClosed(capture.id)
        XCTAssertFalse(exists(url))
    }

    func testDeleteRemovesCopyEvenWithADelayedRemovalPending() throws {
        let url = try XCTUnwrap(janitor.copy(capture, name: "a.png"))
        janitor.dragEnded(capture.id, succeeded: true)
        janitor.captureDeleted(capture.id)
        XCTAssertFalse(exists(url))
        scheduled[0].work()                               // harmless afterwards
    }

    func testStaleDelayedRemovalDoesNotDeleteANewerDragCopy() throws {
        _ = janitor.copy(capture, name: "a.png")
        janitor.dragEnded(capture.id, succeeded: true)
        let newer = try XCTUnwrap(janitor.copy(capture, name: "a.png"))   // dragged again before the delay ran
        scheduled[0].work()
        XCTAssertTrue(exists(newer))
    }
}
