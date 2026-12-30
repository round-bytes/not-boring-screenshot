import AppKit
import XCTest
@testable import NotBoringScreenshot

/// A clock whose seconds the test counts.
@MainActor
final class FakeTicker: Ticking {
    private(set) var tick: (() -> Void)?
    var isRunning: Bool { tick != nil }
    func start(_ tick: @escaping @MainActor () -> Void) { self.tick = tick }
    func stop() { tick = nil }
    func advance(_ seconds: Int = 1) { for _ in 0..<seconds { tick?() } }
}

/// Self-Timer from the request to the capture, with a fake clock, capturer
/// and Esc key. No panel is shown under tests.
@MainActor
final class SelfTimerTests: XCTestCase {
    private var tmp: URL!
    private var suiteName: String!
    private var settings: AppSettings!
    private var capturer: FakeCapturer!
    private var selection: FakeSelection!
    private var presenter: FakePresenter!
    private var ticker: FakeTicker!
    private var key: FakeCancelKey!
    private var displays: FakeDisplays!
    private var timer: SelfTimerController!
    private var coordinator: CaptureCoordinator!
    private var settled = 0
    private var controlDown = false
    private let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
    private let rect = CGRect(x: 100, y: 700, width: 200, height: 100)
    private var local: CGRect { CGRect(x: 100, y: 100, width: 200, height: 100) }

    override func setUp() async throws {
        tmp = try makeTempFolder("SelfTimerTests")
        suiteName = "SelfTimerTests.\(UUID().uuidString)"
        settings = AppSettings(defaults: UserDefaults(suiteName: suiteName)!)
        settings.saveFolder = tmp
        capturer = FakeCapturer(); selection = FakeSelection(); presenter = FakePresenter()
        ticker = FakeTicker(); key = FakeCancelKey(); displays = FakeDisplays()
        selection.result = .area(rect: rect, displayID: 1, screenFrame: screen)
        timer = SelfTimerController(ticker: ticker, cancelKey: key, displays: displays) { [unowned self] in
            XCTAssertFalse(self.timer.showsPanels, "the panels are gone before the last frame is waited for")
            self.settled += 1
        }
        let permission = FakePermission(); permission.isGranted = true
        coordinator = CaptureCoordinator(
            capturer: capturer, permission: permission, permissionUI: FakePermissionUI(), selection: selection, presenter: presenter,
            errors: FakeErrors(), store: CaptureStore(root: tmp.appendingPathComponent("Captures")), settings: settings,
            actions: CaptureActions(settings: settings, pasteboard: makeTestPasteboard(), savePanel: FakeSavePanel()),
            currentDisplay: { (id: 1, frame: CGRect(x: 0, y: 0, width: 1440, height: 900)) },
            isControlDown: { [unowned self] in controlDown }, displays: displays, sound: FakeSound(), selfTimer: timer)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: tmp)
        UserDefaults().removePersistentDomain(forName: suiteName)
    }

    /// Starts Self-Timer and runs `body` once the countdown is up.
    private func counting(_ body: () async throws -> Void) async rethrows {
        let task = Task { await coordinator.startSelfTimer() }
        for _ in 0..<200 where !ticker.isRunning { await Task.yield() }
        XCTAssertTrue(ticker.isRunning)
        try await body()
        await task.value
        XCTAssertFalse(ticker.isRunning); XCTAssertFalse(key.isEnabled, "Esc is given back"); XCTAssertFalse(timer.showsPanels)
    }

    func testCapturesAfterTheInterval() async {
        await counting {
            XCTAssertEqual(selection.dismissCount, 1, "the overlay is gone while counting")
            ticker.advance(4)
            await Task.yield()
            XCTAssertTrue(capturer.calls.isEmpty)
            ticker.advance()
        }
        XCTAssertEqual(capturer.calls, [.rect(local, id: 1, showsCursor: false)], "one capture, of the chosen area")
        XCTAssertEqual(settled, 1)
        XCTAssertEqual(presenter.presented.count, 1)
        XCTAssertEqual(settings.previousArea?.globalRect, rect, "Capture Previous Area can repeat it")
        settings.selfTimerInterval = .s3
        await counting { ticker.advance(3) }
        XCTAssertEqual(capturer.calls.count, 2)
    }

    func testEscCancelsWithNoCapture() async {
        await counting { ticker.advance(2); key.press() }
        XCTAssertTrue(capturer.calls.isEmpty); XCTAssertTrue(presenter.log.isEmpty)
        XCTAssertNil(settings.previousArea)
        await counting { timer.countdown.click() }
        XCTAssertTrue(capturer.calls.isEmpty, "a click on the panel cancels as well")
    }

    func testCancellingTheSelectionStartsNoCountdown() async {
        selection.result = .cancelled
        await coordinator.startSelfTimer()
        XCTAssertFalse(ticker.isRunning); XCTAssertEqual(key.enableCount, 0); XCTAssertTrue(capturer.calls.isEmpty)
    }

    func testDisplayRemovedDuringCountdownCancels() async {
        await counting {
            displays.connected[1] = nil
            timer.screensChanged()
            ticker.advance(10)
        }
        XCTAssertTrue(capturer.calls.isEmpty)
        displays.connected[1] = ("D1", screen)
        await counting {
            displays.connected[1] = ("D1", CGRect(x: 0, y: 0, width: 1024, height: 768))
            timer.screensChanged()
        }
        XCTAssertTrue(capturer.calls.isEmpty, "another resolution: not the area that was chosen")
    }

    func testADisplayThatOnlyMovedKeepsCounting() async {
        await counting {
            displays.connected[1] = ("D1", screen.offsetBy(dx: 1920, dy: 0))
            timer.screensChanged()
            XCTAssertEqual(timer.countdown.frame.midX, screen.midX + 1920, accuracy: 1); XCTAssertEqual(timer.dim.hole, rect.offsetBy(dx: 1920, dy: 0))
            ticker.advance(5)
        }
        XCTAssertEqual(capturer.calls, [.rect(local, id: 1, showsCursor: false)], "the same place on the display")
        XCTAssertEqual(presenter.presented.first?.screenRect, rect.offsetBy(dx: 1920, dy: 0))
    }

    func testCountdownShowsWholeSecondsRemaining() async {
        await counting {
            var seen: [String] = []
            for _ in 0..<5 {
                seen.append(timer.countdown.text)
                XCTAssertTrue(timer.showsPanels)
                ticker.advance()
            }
            XCTAssertEqual(seen, ["5", "4", "3", "2", "1"])
            XCTAssertFalse(timer.showsPanels)
        }
    }

    func testCursorSettingAppliesToTimerCaptures() async {
        settings.showCursorInFullscreen = true
        await counting { ticker.advance(5) }
        XCTAssertEqual(capturer.calls, [.rect(local, id: 1, showsCursor: true)])
    }

    func testASecondTimerRequestWhileCountingIsIgnored() async {
        await counting {
            await coordinator.startSelfTimer()
            await coordinator.start(.fullscreen)
            XCTAssertEqual(selection.selectCount, 1)
            ticker.advance(5)
        }
        XCTAssertEqual(capturer.calls.count, 1)
    }

    func testControlAtTheEndOfTheDragCopiesOnly() async {
        controlDown = true
        await counting { ticker.advance(5) }
        XCTAssertTrue(presenter.log.isEmpty)
    }

    func testAllInOneStartsTheCountdownOnItsSelection() async {
        let overlay = SelectionOverlayController(screens: { [] }, cancelKey: FakeCancelKey())
        let allInOne = AllInOneController(overlay: overlay)
        let permission = FakePermission(); permission.isGranted = true
        coordinator = CaptureCoordinator(
            capturer: capturer, permission: permission, permissionUI: FakePermissionUI(), selection: overlay, presenter: presenter,
            errors: FakeErrors(), store: CaptureStore(root: tmp.appendingPathComponent("Captures")), settings: settings,
            actions: CaptureActions(settings: settings, pasteboard: makeTestPasteboard(), savePanel: FakeSavePanel()),
            currentDisplay: { (id: 1, frame: CGRect(x: 0, y: 0, width: 1440, height: 900)) },
            isControlDown: { false }, displays: displays, sound: FakeSound(), allInOne: allInOne, selfTimer: timer)
        LastSelectionStore(settings: settings, displays: displays).remember(rect, display: 1)
        let task = Task { await coordinator.startAllInOne() }
        for _ in 0..<200 where !overlay.isAdjusting { await Task.yield() }
        XCTAssertNotNil(allInOne.modePanel.button(for: .timer))
        _ = overlay.onKey?(keyEvent("t"))
        for _ in 0..<200 where !ticker.isRunning { await Task.yield() }
        XCTAssertFalse(overlay.isAdjusting, "the overlay is gone while counting")
        ticker.advance(5)
        await task.value
        XCTAssertEqual(capturer.calls, [.rect(local, id: 1, showsCursor: false)])
    }

    func testSpaceDoesNotPickWindowsForTheTimer() async {
        let overlay = SelectionOverlayController(screens: { [] }, cancelKey: FakeCancelKey())
        let task = Task { await overlay.selectArea() }
        await Task.yield()
        overlay.toggleMode()
        XCTAssertEqual(overlay.mode, .area)
        overlay.cancel(); _ = await task.value
        // The next plain capture can again.
        let next = Task { await overlay.select(mode: .area) }
        await Task.yield()
        overlay.toggleMode()
        XCTAssertEqual(overlay.mode, .window)
        overlay.cancel(); _ = await next.value
    }

    func testTheCountdownNeverAppearsInCaptures() {
        for panel in [timer.countdown, timer.dim] as [NSPanel] {
            XCTAssertFalse(CaptureVisibility.appearsInCaptures(panel))
            XCTAssertFalse(panel is AppearsInCaptures); XCTAssertFalse(panel.canBecomeKey)
        }
        XCTAssertTrue(timer.dim.ignoresMouseEvents, "the app under the area can still be used")
        XCTAssertFalse(timer.countdown.ignoresMouseEvents)
    }

    func testThePanelIsAtTheTopOfTheScreen() {
        let one = timer.countdown
        one.text = "5"
        let frame = CountdownPanel.frame(size: one.size, screen: screen)
        XCTAssertEqual(frame.size, CGSize(width: 111, height: 64))
        XCTAssertEqual(frame.midX, screen.midX, accuracy: 1); XCTAssertEqual(screen.maxY - frame.maxY, 58)
        one.text = "10"
        XCTAssertGreaterThan(one.size.width, frame.width, "room for the second digit")
        let small = CGRect(x: 0, y: 0, width: 200, height: 80)
        XCTAssertTrue(small.contains(CountdownPanel.frame(size: one.size, screen: small)))
    }

    func testTheIntervalIsStored() {
        XCTAssertEqual(settings.selfTimerInterval, .s5)
        settings.selfTimerInterval = .s10
        XCTAssertEqual(AppSettings(defaults: UserDefaults(suiteName: suiteName)!).selfTimerInterval, .s10)
        XCTAssertEqual(SelfTimerInterval.allCases.map(\.seconds), [3, 5, 10])
    }
}
