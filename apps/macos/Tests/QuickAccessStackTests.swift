import XCTest
@testable import NotBoringScreenshot

func makeCapture(id: UUID = UUID(), kind: CaptureKind = .fullscreen, pixelSize: CGSize = CGSize(width: 800, height: 400),
                 scale: CGFloat = 2, screenRect: CGRect? = nil) -> Capture {
    Capture(id: id, fileURL: URL(fileURLWithPath: "/tmp/\(id.uuidString).png"), pixelSize: pixelSize, scale: scale, kind: kind,
            screenRect: screenRect, displayID: 1, createdAt: Date(timeIntervalSince1970: 1_800_000_000), savedURL: nil)
}

final class QuickAccessStackTests: XCTestCase {
    private var stack = QuickAccessStack()

    private func add(_ n: Int) -> [UUID] {
        (0..<n).map { _ in
            let c = makeCapture()
            stack.add(c)
            return c.id
        }
    }

    func testAddingASixthEvictsTheOldestIntoRecentlyClosed() {
        let ids = add(5)
        let sixth = makeCapture()
        let evicted = stack.add(sixth)
        XCTAssertEqual(evicted?.id, ids[0])
        XCTAssertEqual(stack.items.map(\.id), Array(ids[1...4]) + [sixth.id])   // oldest first, newest last (on top)
        XCTAssertEqual(stack.visible.map(\.id), stack.items.map(\.id))
        XCTAssertEqual(stack.drainEvicted().map(\.id), [ids[0]])
        XCTAssertEqual(stack.restoreLast()?.id, ids[0], "the retired thumbnail can be restored")
    }

    func testItemsNeverExceedFive() {
        _ = add(9)
        XCTAssertEqual(stack.items.count, 5)
    }

    func testClosingOneNeverBringsAnythingBackByItself() {
        let ids = add(6)                       // ids[0] was retired by the sixth
        stack.close(id: ids[5])
        XCTAssertEqual(stack.items.map(\.id), Array(ids[1...4]))
    }

    func testRestoringIntoAFullStackRetiresTheOldest() {
        let ids = add(5)
        let extra = makeCapture()
        stack.add(extra)                       // retires ids[0]
        _ = stack.drainEvicted()
        stack.close(id: extra.id)
        stack.add(makeCapture())               // full again, nothing retired
        XCTAssertTrue(stack.drainEvicted().isEmpty)
        XCTAssertEqual(stack.restoreLast()?.id, extra.id)
        XCTAssertEqual(stack.drainEvicted().map(\.id), [ids[1]])
        XCTAssertEqual(stack.items.count, 5)
        XCTAssertEqual(stack.items.last?.id, extra.id, "a restored thumbnail goes on top")
    }

    func testRestoreLastReturnsMostRecentlyClosed() {
        let ids = add(2); let a = ids[0], b = ids[1]
        stack.close(id: a); stack.close(id: b); XCTAssertEqual(stack.restoreLast()?.id, b); XCTAssertEqual(stack.restoreLast()?.id, a); XCTAssertNil(stack.restoreLast())
    }

    func testRestoredItemIsVisibleAgain() {
        let ids = add(1)
        stack.close(id: ids[0]); _ = stack.restoreLast()
        XCTAssertEqual(stack.visible.map(\.id), ids)
    }

    func testOnlyFiveRecentlyClosedAreKept() {
        let ids = add(6)
        ids.forEach { stack.close(id: $0) }
        let restored = (0..<6).map { _ in stack.restoreLast()?.id }
        XCTAssertEqual(restored.compactMap { $0 }.count, 5)
        XCTAssertNil(restored[5])
        XCTAssertEqual(restored[0], ids[5])
    }

    func testCloseAllCanBeRestoredOneByOne() {
        let ids = add(3)
        stack.closeAll()
        XCTAssertTrue(stack.items.isEmpty)
        XCTAssertEqual(stack.restoreLast()?.id, ids[2])
    }

    func testCapturesFallingOffRecentlyClosedAreReportedOnce() {
        let ids = add(5)
        stack.closeAll()
        XCTAssertEqual(stack.drainForgotten(), [], "five closed captures are all still restorable")
        let sixth = makeCapture()
        stack.add(sixth)
        stack.close(id: sixth.id)
        XCTAssertEqual(stack.drainForgotten().map(\.id), [ids[0]])
        XCTAssertEqual(stack.drainForgotten(), [])
        XCTAssertFalse(stack.contains(id: ids[0]))
        XCTAssertTrue(stack.contains(id: ids[1]), "recently closed still counts")
        XCTAssertTrue(stack.contains(id: sixth.id))
    }

    func testRemoveIsNotRestorable() {
        let ids = add(1)
        stack.remove(id: ids[0])
        XCTAssertTrue(stack.items.isEmpty); XCTAssertNil(stack.restoreLast())
    }

    func testReplaceKeepsPositionAndUpdatesFields() {
        let ids = add(3)
        var c = stack.items[1]; c.savedURL = URL(fileURLWithPath: "/tmp/saved.png")
        stack.replace(c)
        XCTAssertEqual(stack.items.map(\.id), ids)
        XCTAssertEqual(stack.items[1].savedURL, c.savedURL)
    }

    func testClosingUnknownIDDoesNothing() {
        _ = add(1)
        stack.close(id: UUID())
        XCTAssertEqual(stack.items.count, 1); XCTAssertNil(stack.restoreLast())
    }
}
