import AppKit
import XCTest
@testable import NotBoringScreenshot

/// Two-finger swipes on a card.
@MainActor
final class CardSwipeTests: XCTestCase {
    private var tmp: URL!
    private var suiteName: String!
    private var settings: AppSettings!
    private var controller: QuickAccessController!

    override func setUp() async throws {
        tmp = try makeTempFolder("CardSwipeTests")
        suiteName = "CardSwipeTests.\(UUID().uuidString)"
        settings = AppSettings(defaults: UserDefaults(suiteName: suiteName)!)
        settings.overlaySide = .left
        let actions = CaptureActions(settings: settings, pasteboard: NSPasteboard.withUniqueName(), savePanel: FakeSavePanel())
        controller = QuickAccessController(settings: settings, actions: actions, hooks: FakeHooks(isCloudAvailable: false))
        controller.schedule = { _, _ in {} }
    }

    override func tearDown() async throws {
        controller.closeAll()
        UserDefaults().removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: tmp)
    }

    private func present() throws -> Capture {
        let id = UUID(), file = tmp.appendingPathComponent("\(id).png")
        try ImageFileWriter.writePNG(makeTestImage(), scale: 1, to: file)
        let capture = Capture(id: id, fileURL: file, pixelSize: CGSize(width: 20, height: 10), scale: 1, kind: .area,
                              screenRect: nil, displayID: CGMainDisplayID(), createdAt: Date(), savedURL: nil)
        controller.present(capture)
        return capture
    }

    /// Fingers moving by `(dx, dy)` and lifting, with natural scrolling.
    private func swipe(_ id: UUID, dx: CGFloat, dy: CGFloat, inverted: Bool = true) throws {
        let view = try XCTUnwrap(controller.panels[id]?.thumbnail)
        let sign: CGFloat = inverted ? 1 : -1
        view.swipe(phase: .began, deltaX: 0, deltaY: 0, inverted: inverted)
        view.swipe(phase: .changed, deltaX: dx / 2 * sign, deltaY: dy / 2 * sign, inverted: inverted)
        view.swipe(phase: .changed, deltaX: dx / 2 * sign, deltaY: dy / 2 * sign, inverted: inverted)
        view.swipe(phase: .ended, deltaX: 0, deltaY: 0, inverted: inverted)
    }

    func testTowardTheEdgeClosesAndItCanBeRestored() throws {
        let c = try present()
        try swipe(c.id, dx: -80, dy: 5)
        XCTAssertFalse(controller.isShowing(id: c.id))
        controller.restoreRecentlyClosed()
        XCTAssertTrue(controller.isShowing(id: c.id))
    }

    func testAwayFromTheEdgeOrTooShortStays() throws {
        let c = try present()
        let resting = try XCTUnwrap(controller.restingFrames[c.id])
        try swipe(c.id, dx: 200, dy: 0)
        try swipe(c.id, dx: -30, dy: 0)
        XCTAssertTrue(controller.isShowing(id: c.id))
        XCTAssertEqual(controller.restingFrames[c.id], resting)
    }

    func testTheOtherSideAndTheOtherScrollingSettingWork() throws {
        settings.overlaySide = .right
        let c = try present()
        try swipe(c.id, dx: 80, dy: 0, inverted: false)
        XCTAssertFalse(controller.isShowing(id: c.id))
    }

    func testDownwardsHidesEveryCard() throws {
        let c = try present()
        try swipe(c.id, dx: 4, dy: 90)
        XCTAssertTrue(controller.isHidden)
        XCTAssertTrue(controller.contains(id: c.id), "nothing was closed")
    }

    func testTheCardFollowsOnlyTowardItsEdge() {
        XCTAssertEqual(CardSwipe.offset(for: CGVector(dx: -40, dy: 3), side: .left), -40)
        XCTAssertEqual(CardSwipe.offset(for: CGVector(dx: 40, dy: 3), side: .left), 0)
        XCTAssertEqual(CardSwipe.offset(for: CGVector(dx: -10, dy: 40), side: .left), 0)
        XCTAssertEqual(CardSwipe.outcome(for: CGVector(dx: 0, dy: -90), side: .left), .stay)
    }

    func testACardThatIsUploadingStays() throws {
        let c = try present()
        controller.isUploading = { _ in true }
        try swipe(c.id, dx: -90, dy: 0)
        XCTAssertTrue(controller.isShowing(id: c.id))
    }
}
