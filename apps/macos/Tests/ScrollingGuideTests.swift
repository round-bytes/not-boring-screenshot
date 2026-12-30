import AppKit
import XCTest
@testable import NotBoringScreenshot

/// The pages that say how a scrolling capture is done, and when they show.
@MainActor
final class ScrollingGuideTests: XCTestCase {
    private final class FakeGuide: ScrollingGuiding {
        var wasShown = false
        private(set) var shows = 0
        private(set) var closes = 0
        func show() { shows += 1; wasShown = true }
        func close() { closes += 1 }
    }

    private var suiteName: String!
    private var defaults: UserDefaults!
    private var overlay: SelectionOverlayController!
    private let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)

    override func setUp() async throws {
        suiteName = "ScrollingGuideTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        overlay = SelectionOverlayController(screens: { [] }, cancelKey: FakeCancelKey())
    }

    override func tearDown() async throws { UserDefaults().removePersistentDomain(forName: suiteName) }

    private func makeFlow(_ guide: FakeGuide) -> ScrollingFlow {
        ScrollingFlow(session: ScrollingSession(sources: FakeScrollingSources(), watch: FakeRecordingWatch()), overlay: overlay,
                      shortcuts: ScrollingShortcutStore(defaults: defaults, isCloudAvailable: false),
                      autoScroll: AutoScrollSwitch(AppSettings(defaults: defaults), permission: FakeScrolls(), notices: FakeNotices()),
                      scrolls: FakeScrolls(), keys: SessionKeys(chords: FakeChordRegistrar(), escape: FakeCancelKey(), isDown: { _ in false }), guide: guide)
    }

    func testTheFirstCaptureShowsTheGuideAndTheNextOneTheArea() async throws {
        let guide = FakeGuide(), flow = makeFlow(guide)
        let first = try await flow.capture(from: nil, on: (id: 1, frame: screen))
        XCTAssertNil(first); XCTAssertEqual(guide.shows, 1); XCTAssertFalse(flow.isActive); XCTAssertFalse(overlay.isAdjusting)
        let second = Task { try await flow.capture(from: nil, on: (id: 1, frame: screen)) }
        for _ in 0..<100 where !overlay.isAdjusting { await Task.yield() }
        XCTAssertTrue(overlay.isAdjusting); XCTAssertEqual(guide.shows, 1); XCTAssertEqual(guide.closes, 1, "out of the picture")
        flow.help.button.performClick()
        let left = try await second.value
        XCTAssertNil(left); XCTAssertEqual(guide.shows, 2, "the question mark shows it again"); XCTAssertFalse(flow.isActive)
    }

    func testTheButtonGoesThroughThePagesAndThenStarts() {
        let model = ScrollingGuideModel()
        for page in ScrollingGuideModel.Page.allCases.dropFirst() {
            XCTAssertTrue(model.advance()); XCTAssertEqual(model.page, page)
        }
        XCTAssertFalse(model.advance())
        let guide = ScrollingGuide(defaults: defaults)
        XCTAssertFalse(guide.wasShown)
        guide.model.page = .trouble
        guide.show()
        XCTAssertTrue(guide.wasShown); XCTAssertEqual(guide.model.page, .area, "from the start each time")
    }

    func testTheQuestionMarkKeepsClearOfTheButtonsAndOnTheScreen() {
        let size = CGSize(width: 20, height: 20), panel = CGRect(x: 600, y: 80, width: 300, height: 32)
        XCTAssertEqual(ControlsPlacement.cornerFrame(size: size, area: CGRect(x: 300, y: 130, width: 900, height: 500), screen: screen, panel: panel),
                       CGRect(x: 1165, y: 86, width: 20, height: 20))
        let narrow = ControlsPlacement.cornerFrame(size: size, area: CGRect(x: 700, y: 130, width: 100, height: 500), screen: screen, panel: panel)
        XCTAssertGreaterThan(narrow.minX, panel.maxX)
        let atTheEdge = panel.offsetBy(dx: 535, dy: 0)
        let left = ControlsPlacement.cornerFrame(size: size, area: CGRect(x: 1340, y: 130, width: 100, height: 500), screen: screen, panel: atTheEdge)
        XCTAssertLessThan(left.maxX, atTheEdge.minX)
    }

    func testRenderTheGuide() throws {
        guard let dir = ProcessInfo.processInfo.environment["NBS_SNAPSHOT_DIR"] else { throw XCTSkip("NBS_SNAPSHOT_DIR is not set") }
        for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let guide = ScrollingGuide(defaults: defaults), window = try XCTUnwrap(guide.window)
            window.appearance = NSAppearance(named: appearance)
            for page in ScrollingGuideModel.Page.allCases {
                guide.model.page = page
                RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
                let frame = try XCTUnwrap(window.contentView?.superview), rep = try ScreenPhoto.picture(of: frame)
                try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: dir).appendingPathComponent("scrollguide-\(page)-\(suffix).png"))
            }
        }
    }
}
