import XCTest
@testable import NotBoringScreenshot

final class SelectionModelTests: XCTestCase {
    private var m = SelectionModel(screenFrame: CGRect(x: 0, y: 0, width: 1440, height: 900))

    func testDragUpAndLeftNormalises() {
        var m = SelectionModel(screenFrame: CGRect(x: 0, y: 0, width: 1440, height: 900))
        m.begin(at: CGPoint(x: 300, y: 300)); m.drag(to: CGPoint(x: 100, y: 200))
        XCTAssertEqual(m.rect, CGRect(x: 100, y: 200, width: 200, height: 100))
    }

    func testDragIsClampedToTheScreenItStartedOn() {
        m.begin(at: CGPoint(x: 1400, y: 880)); m.drag(to: CGPoint(x: 2000, y: 1200))
        XCTAssertEqual(m.rect, CGRect(x: 1400, y: 880, width: 40, height: 20))
    }

    func testClampOnASecondaryScreenWithNegativeOrigin() {
        var m = SelectionModel(screenFrame: CGRect(x: -1920, y: 300, width: 1920, height: 1080))
        m.begin(at: CGPoint(x: -100, y: 400)); m.drag(to: CGPoint(x: 50, y: 100))
        XCTAssertEqual(m.rect, CGRect(x: -100, y: 300, width: 100, height: 100))
    }

    func testClickWithoutDragCancels() {
        m.begin(at: CGPoint(x: 10, y: 10)); XCTAssertNil(m.end())
        m.begin(at: CGPoint(x: 10, y: 10)); m.drag(to: CGPoint(x: 12, y: 12)); XCTAssertNil(m.end())
        m.begin(at: CGPoint(x: 10, y: 10)); m.drag(to: CGPoint(x: 13, y: 13)); XCTAssertEqual(m.end(), CGRect(x: 10, y: 10, width: 3, height: 3))
    }
}

/// The adjustable selection: moved, resized, typed, locked to a shape.
final class AdjustableSelectionTests: XCTestCase {
    private let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
    private let base = CGRect(x: 400, y: 300, width: 320, height: 180)

    private func model(_ rect: CGRect? = nil, in screen: CGRect? = nil) -> SelectionModel {
        var m = SelectionModel(screenFrame: screen ?? self.screen)
        m.beginAdjusting(rect ?? base, in: screen ?? self.screen)
        return m
    }

    func testAPlainSelectionTakesNoAdjustments() {
        var m = SelectionModel(screenFrame: screen)
        m.begin(at: CGPoint(x: 100, y: 100)); m.drag(to: CGPoint(x: 200, y: 200))
        let before = m.rect
        XCTAssertFalse(m.isAdjustable)
        m.move(by: CGSize(width: 5, height: 5)); m.resize(.top, to: .zero); m.setSize(width: 9, height: 9); m.toggleFullScreen()
        XCTAssertEqual(m.rect, before)
        XCTAssertNil(m.handle(at: CGPoint(x: 100, y: 100), tolerance: 8))
    }

    func testMoveClampsToTheScreen() {
        var m = model()
        m.move(by: CGSize(width: 10, height: -20))
        XCTAssertEqual(m.rect, CGRect(x: 410, y: 280, width: 320, height: 180))
        m.move(by: CGSize(width: 5000, height: 5000))
        XCTAssertEqual(m.rect, CGRect(x: 1120, y: 720, width: 320, height: 180))
        m.move(by: CGSize(width: -5000, height: -5000))
        XCTAssertEqual(m.rect, CGRect(x: 0, y: 0, width: 320, height: 180))

        let left = CGRect(x: -1920, y: 300, width: 1920, height: 1080)
        m = model(CGRect(x: -500, y: 400, width: 320, height: 180), in: left)
        m.move(by: CGSize(width: 900, height: -900))
        XCTAssertEqual(m.rect, CGRect(x: -320, y: 300, width: 320, height: 180), "kept on the display it is on")
    }

    func testResizeFromEachHandle() {
        let p = CGPoint(x: 500, y: 400)                      // inside the selection
        for handle in SelectionHandle.allCases {
            var m = model()
            m.resize(handle, to: p)
            let r = m.rect!
            // The sides the handle holds went to the pointer; the others stayed.
            XCTAssertEqual(r.minX, handle.horizontal < 0 ? 500 : 400, "\(handle)")
            XCTAssertEqual(r.maxX, handle.horizontal > 0 ? 500 : 720, "\(handle)")
            XCTAssertEqual(r.minY, handle.vertical < 0 ? 400 : 300, "\(handle)")
            XCTAssertEqual(r.maxY, handle.vertical > 0 ? 400 : 480, "\(handle)")
        }
        var m = model()
        m.resize(.topRight, to: CGPoint(x: 9000, y: 9000))
        XCTAssertEqual(m.rect, CGRect(x: 400, y: 300, width: 1040, height: 600), "stopped by the screen")
    }

    func testResizeHonoursAspectLock() {
        for lock in AspectLock.allCases {
            guard let ratio = lock.ratio else { continue }
            for handle in SelectionHandle.allCases {
                for p in [CGPoint(x: 900, y: 120), CGPoint(x: 60, y: 850), CGPoint(x: 5000, y: -5000), CGPoint(x: 520, y: 390)] {
                    var m = model()
                    m.aspect = lock
                    let before = m.rect!
                    m.resize(handle, to: p)
                    let r = m.rect!
                    XCTAssertEqual(r.height, r.width / ratio, accuracy: 0.5, "\(lock) \(handle) \(p): \(r)")
                    XCTAssertTrue(screen.contains(r), "\(lock) \(handle) \(p): \(r)")
                    if handle.horizontal < 0 { XCTAssertEqual(r.maxX, before.maxX) }
                    if handle.horizontal > 0 { XCTAssertEqual(r.minX, before.minX) }
                    if handle.vertical < 0 { XCTAssertEqual(r.maxY, before.maxY) }
                    if handle.vertical > 0 { XCTAssertEqual(r.minY, before.minY) }
                }
            }
        }
        var m = model()
        m.aspect = .r16x9
        m.resize(.bottomRight, to: CGPoint(x: 1040, y: 400))
        XCTAssertEqual(m.rect!.width, 640)
        XCTAssertEqual(m.rect!.height, 640 * 9 / 16, accuracy: 0.5)
    }

    func testResizeMinimumIs8Points() {
        for handle in SelectionHandle.allCases {
            var m = model()
            // Dragged far past the opposite side: it stops, never flips.
            m.resize(handle, to: CGPoint(x: handle.horizontal < 0 ? 1400 : 0, y: handle.vertical < 0 ? 890 : 0))
            XCTAssertEqual(m.rect!.width, handle.horizontal == 0 ? 320 : 8, "\(handle)")
            XCTAssertEqual(m.rect!.height, handle.vertical == 0 ? 180 : 8, "\(handle)")
        }
        var m = model()
        m.setSize(width: 1, height: 0)
        XCTAssertEqual(m.rect!.size, CGSize(width: 8, height: 8))
        m = model()
        m.aspect = .r16x9
        m.setSize(width: 1, height: nil)
        XCTAssertGreaterThanOrEqual(min(m.rect!.width, m.rect!.height), 8, "both sides, with a lock")
    }

    func testSetSizeKeepsTheTopLeftCorner() {
        var m = model()
        m.setSize(width: 200, height: nil)
        XCTAssertEqual(m.rect, CGRect(x: 400, y: 300, width: 200, height: 180))
        m.setSize(width: nil, height: 100)
        XCTAssertEqual(m.rect, CGRect(x: 400, y: 380, width: 200, height: 100))
        m.aspect = .r1x1
        m.setSize(width: 150, height: nil)
        XCTAssertEqual(m.rect!.size, CGSize(width: 150, height: 150), "the other side follows the lock")
        m.setSize(width: nil, height: 90)
        XCTAssertEqual(m.rect!.size, CGSize(width: 90, height: 90))
    }

    func testSetSizeClampsToTheScreen() {
        var m = model()
        m.setSize(width: 99999, height: nil)
        XCTAssertEqual(m.rect, CGRect(x: 0, y: 300, width: 1440, height: 180))
        m.setSize(width: nil, height: 99999)
        XCTAssertEqual(m.rect, screen)
        m = model()
        m.setSize(width: 1200, height: nil)
        XCTAssertEqual(m.rect, CGRect(x: 240, y: 300, width: 1200, height: 180), "slid back onto the screen")
        m.aspect = .r16x9
        m.setSize(width: 99999, height: nil)
        XCTAssertEqual(m.rect!.width / m.rect!.height, 16.0 / 9, accuracy: 0.01)
        XCTAssertTrue(screen.contains(m.rect!))
    }

    func testToggleFullScreenRestores() {
        var m = model()
        m.aspect = .r4x3
        let before = m.rect
        m.toggleFullScreen()
        XCTAssertEqual(m.rect, screen)
        XCTAssertEqual(m.aspect, .freeform, "the whole screen has its own shape")
        m.toggleFullScreen()
        XCTAssertEqual(m.rect, before)
        XCTAssertEqual(m.aspect, .r4x3)

        m = model(screen)                                    // opened on the whole screen: nothing to go back to
        m.toggleFullScreen()
        XCTAssertEqual(m.rect, CGRect(x: 288, y: 180, width: 864, height: 540))
    }

    func testAspectChangeRefitsAroundTheCentre() {
        for lock in AspectLock.allCases {
            var m = model()
            m.aspect = lock
            let r = m.rect!
            XCTAssertEqual(r.midX, base.midX, accuracy: 0.5, "\(lock)")
            XCTAssertEqual(r.midY, base.midY, accuracy: 0.5, "\(lock)")
            XCTAssertTrue(base.contains(r), "\(lock) stays inside what was selected")
            if let ratio = lock.ratio { XCTAssertEqual(r.height, r.width / ratio, accuracy: 0.5) } else { XCTAssertEqual(r, base) }
        }
        // One shape after another does not wear the selection away.
        var m = model()
        for lock in [AspectLock.r1x1, .r9x16, .r16x9] { m.aspect = lock }
        XCTAssertEqual(m.rect, base, "320 × 180 is 16:9 already")
    }

    func testHandleHitTesting() {
        let m = model()
        for handle in SelectionHandle.allCases {
            let p = handle.point(on: base)
            XCTAssertEqual(m.handle(at: p, tolerance: 8), handle)
            let out = CGPoint(x: p.x + handle.horizontal * 7, y: p.y + handle.vertical * 7)
            XCTAssertEqual(m.handle(at: out, tolerance: 8), handle, "7 points outside")
            let far = CGPoint(x: p.x + handle.horizontal * 9, y: p.y + handle.vertical * 9)
            XCTAssertNil(m.handle(at: far, tolerance: 8), "9 points outside")
        }
        XCTAssertNil(m.handle(at: CGPoint(x: base.midX, y: base.midY), tolerance: 8))
        XCTAssertEqual(m.handle(at: CGPoint(x: 720, y: 350), tolerance: 8), .right, "anywhere along an edge")
        // The middle of the smallest selection still moves it.
        XCTAssertNil(model(CGRect(x: 100, y: 100, width: 8, height: 8)).handle(at: CGPoint(x: 104, y: 104), tolerance: 8))
    }

    func testDragWithALockDrawsThatShape() {
        for end in [CGPoint(x: 900, y: 500), CGPoint(x: 200, y: 500), CGPoint(x: 900, y: 100), CGPoint(x: 0, y: 0), CGPoint(x: 5000, y: 5000)] {
            var m = SelectionModel(screenFrame: screen)
            m.aspect = .r3x2
            m.begin(at: CGPoint(x: 600, y: 300))
            m.drag(to: end)
            let r = m.rect!
            XCTAssertEqual(r.height, r.width / 1.5, accuracy: 0.5)
            XCTAssertTrue(screen.contains(r))
            XCTAssertTrue(r.minX == 600 || r.maxX == 600); XCTAssertTrue(r.minY == 300 || r.maxY == 300)
        }
    }

    func testMarksAreWholeAtTheScreensEdges() {
        let bounds = CGRect(x: 0, y: 0, width: 1440, height: 900)
        for handle in SelectionHandle.allCases {
            for r in [base, bounds, CGRect(x: 0, y: 0, width: 8, height: 8)] {
                for mark in SelectionMarks.rects(for: handle, on: r, in: bounds) {
                    XCTAssertTrue(bounds.contains(mark.insetBy(dx: -ChromeDrawing.selectionMarkEdge, dy: -ChromeDrawing.selectionMarkEdge)), "\(handle) on \(r): \(mark)")
                }
            }
            for mark in SelectionMarks.rects(for: handle, on: base, in: bounds) {
                let edges = [abs(mark.midX - base.minX), abs(mark.midX - base.maxX), abs(mark.midY - base.minY), abs(mark.midY - base.maxY)]
                XCTAssertEqual(edges.min() ?? 1, 0, "centred on the edge: \(handle) \(mark)")
            }
        }
    }
}

@MainActor
final class LastSelectionStoreTests: XCTestCase {
    private var suiteName = ""
    private var defaults: UserDefaults!
    private var settings: AppSettings!
    private let displays = FakeDisplays()
    private var store: LastSelectionStore!
    private let first = CGRect(x: 0, y: 0, width: 1440, height: 900)
    private let second = CGRect(x: -1920, y: 0, width: 1920, height: 1080)

    override func setUp() async throws {
        suiteName = "LastSelectionStoreTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)!
        settings = AppSettings(defaults: defaults)
        displays.connected[2] = ("D2", second)
        store = LastSelectionStore(settings: settings, displays: displays)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suiteName)
    }

    func testLastSelectionIsPerDisplay() {
        let a = CGRect(x: 10, y: 20, width: 300, height: 200), b = CGRect(x: -900, y: 50, width: 640, height: 480)
        XCTAssertNil(store.rect(for: 1, screenFrame: first))
        store.remember(a, display: 1); store.remember(b, display: 2)
        XCTAssertEqual(store.rect(for: 1, screenFrame: first), a)
        XCTAssertEqual(store.rect(for: 2, screenFrame: second), b)
        XCTAssertEqual(store.newest()?.globalRect, b)
        store.remember(a, display: 1)
        XCTAssertEqual(store.newest()?.globalRect, a, "Capture Previous Area takes the newest")
        XCTAssertEqual(settings.lastSelections.count, 2)

        let again = LastSelectionStore(settings: AppSettings(defaults: defaults), displays: displays)
        XCTAssertEqual(again.rect(for: 2, screenFrame: second), b, "kept across launches")
        // The display moved in the arrangement: the same place on it.
        XCTAssertEqual(again.rect(for: 2, screenFrame: second.offsetBy(dx: 3360, dy: 100)), b.offsetBy(dx: 3360, dy: 100))
    }

    func testLastSelectionThatNoLongerFitsIsDropped() {
        displays.connected[1] = ("D1", CGRect(x: 0, y: 0, width: 3840, height: 2160))
        store.remember(CGRect(x: 0, y: 0, width: 3000, height: 800), display: 1)
        XCTAssertNotNil(store.newest())
        displays.connected[1] = ("D1", first)
        XCTAssertNil(store.rect(for: 1, screenFrame: first))
        XCTAssertNil(store.newest(), "Capture Previous Area has nothing to take either")
        displays.connected[1] = nil
        XCTAssertNil(store.newest(), "the display is gone")
    }

    func testPreviousAreaMigratesIntoTheStore() throws {
        let old = PreviousArea(displayUUID: "D1", localRect: CGRect(x: 100, y: 100, width: 200, height: 50),
                               globalRect: CGRect(x: 100, y: 750, width: 200, height: 50), screenFrame: first)
        defaults.set(try JSONEncoder().encode(old), forKey: "previousArea")
        let migrated = AppSettings(defaults: defaults)
        XCTAssertEqual(LastSelectionStore(settings: migrated, displays: displays).rect(for: 1, screenFrame: first), old.globalRect)
        XCTAssertNil(defaults.object(forKey: "previousArea"), "moved once")
        XCTAssertEqual(AppSettings(defaults: defaults).lastSelections, [old])
    }
}

final class WindowPickerTests: XCTestCase {
    private let front = WindowInfo(id: 1, frame: CGRect(x: 0, y: 0, width: 400, height: 300), appName: "Front", title: "")
    private let back = WindowInfo(id: 2, frame: CGRect(x: 100, y: 100, width: 800, height: 600), appName: "Back", title: "")
    private let p = CGPoint(x: 150, y: 150)

    func testPicksFrontMostWindowUnderPoint() {          // windows listed front to back; both contain the point
        XCTAssertEqual(WindowPicker.window(at: p, in: [front, back])?.id, front.id)
    }

    func testPicksBackWindowWhereOnlyItIsUnderThePoint() {
        XCTAssertEqual(WindowPicker.window(at: CGPoint(x: 700, y: 500), in: [front, back])?.id, back.id)
    }

    func testNoWindowUnderPoint() { XCTAssertNil(WindowPicker.window(at: CGPoint(x: -5, y: -5), in: [front, back])) }
}

@MainActor
final class SelectionOverlayControllerTests: XCTestCase {
    private let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
    private let w = WindowInfo(id: 9, frame: CGRect(x: 100, y: 100, width: 300, height: 200), appName: "A", title: "T")

    /// No screens, so no panel is ever shown during tests.
    private func makeController() -> SelectionOverlayController {
        SelectionOverlayController(screens: { [] }, cancelKey: FakeCancelKey())
    }

    func testScreenParametersChangeCancelsPendingSelect() async {
        let c = makeController()
        let task = Task { await c.select(mode: .area) }
        await Task.yield()
        c.screenParametersDidChange()
        let result = await task.value
        XCTAssertEqual(result, .cancelled)
    }

    func testSelectResolvesExactlyOnce() async {
        let c = makeController()
        let task = Task { await c.select(mode: .area) }
        await Task.yield()
        c.cancel(); c.cancel(); c.screenParametersDidChange()
        let result = await task.value
        XCTAssertEqual(result, .cancelled)
    }

    func testDismissIsSafeTwice() {
        let c = makeController()
        c.dismiss(); c.dismiss()
    }

    func testAreaDragResolvesArea() async {
        let c = makeController()
        let task = Task { await c.select(mode: .area) }
        await Task.yield()
        c.mouseDown(at: CGPoint(x: 100, y: 700), screenFrame: screen, displayID: 3)
        c.mouseDragged(to: CGPoint(x: 300, y: 800))
        c.mouseUp()
        let result = await task.value
        XCTAssertEqual(result, .area(rect: CGRect(x: 100, y: 700, width: 200, height: 100), displayID: 3, screenFrame: screen))
    }

    func testPlainAreaCaptureStillCapturesOnMouseUp() async {
        let c = makeController()
        let task = Task { await c.select(mode: .area) }
        await Task.yield()
        XCTAssertFalse(c.isAdjusting)
        c.mouseDown(at: CGPoint(x: 100, y: 700), screenFrame: screen, displayID: 3)
        c.mouseDragged(to: CGPoint(x: 300, y: 800))
        XCTAssertEqual(c.drag?.isAdjustable, false)
        c.mouseUp()
        let result = await task.value
        XCTAssertEqual(result, .area(rect: CGRect(x: 100, y: 700, width: 200, height: 100), displayID: 3, screenFrame: screen))
        XCTAssertFalse(c.isAdjusting)
    }

    private let start = CGRect(x: 400, y: 300, width: 320, height: 180)

    /// An adjustable selection up on `screen`, display 3.
    private func adjusting(_ body: (SelectionOverlayController) -> Void) async -> SelectionResult {
        let c = makeController()
        let task = Task { await c.adjust(start, displayID: 3, screenFrame: screen) }
        await Task.yield()
        XCTAssertTrue(c.isAdjusting)
        body(c)
        return await task.value
    }

    func testAnAdjustableSelectionStaysUpUntilFinished() async {
        let result = await adjusting { c in
            XCTAssertEqual(c.adjusted?.rect, start)
            c.mouseDown(at: CGPoint(x: 500, y: 400), screenFrame: screen, displayID: 3)
            c.mouseDragged(to: CGPoint(x: 520, y: 390))
            c.mouseDragged(to: CGPoint(x: 540, y: 380))
            c.mouseUp()
            XCTAssertEqual(c.adjusted?.rect, start.offsetBy(dx: 40, dy: -20), "moved by the whole drag, once")
            c.finishAdjusting()
        }
        XCTAssertEqual(result, .area(rect: start.offsetBy(dx: 40, dy: -20), displayID: 3, screenFrame: screen))
    }

    func testAHandleKeepsItsDistanceFromThePointer() async {
        _ = await adjusting { c in
            c.mouseDown(at: CGPoint(x: 724, y: 296), screenFrame: screen, displayID: 3)     // 4 points off the corner
            c.mouseDragged(to: CGPoint(x: 724, y: 296))
            XCTAssertEqual(c.adjusted?.rect, start, "no jump")
            c.mouseDragged(to: CGPoint(x: 744, y: 276))
            c.mouseUp()
            XCTAssertEqual(c.adjusted?.rect, CGRect(x: 400, y: 280, width: 340, height: 200))
            c.cancel()
        }
    }

    func testDraggingOutsideDrawsANewSelection() async {
        let other = CGRect(x: 1440, y: 0, width: 1000, height: 800)
        let result = await adjusting { c in
            c.mouseDown(at: CGPoint(x: 100, y: 100), screenFrame: screen, displayID: 3)
            c.mouseUp()
            XCTAssertEqual(c.adjusted?.rect, start, "a click outside keeps the selection")
            c.updateAdjusted { $0.aspect = .r1x1 }
            c.mouseDown(at: CGPoint(x: 1500, y: 100), screenFrame: other, displayID: 4)
            c.mouseDragged(to: CGPoint(x: 1600, y: 150))
            c.mouseUp()
            XCTAssertEqual(c.adjusted?.rect, CGRect(x: 1500, y: 100, width: 100, height: 100), "on another display, the lock kept")
            c.finishAdjusting()
        }
        XCTAssertEqual(result, .area(rect: CGRect(x: 1500, y: 100, width: 100, height: 100), displayID: 4, screenFrame: other))
    }

    func testArrowKeysNudgeAndResize() async {
        _ = await adjusting { c in
            c.arrowKey(dx: 1, dy: 0, shift: false, option: false)
            c.arrowKey(dx: 0, dy: 1, shift: true, option: false)
            XCTAssertEqual(c.adjusted?.rect, start.offsetBy(dx: 1, dy: 10))
            // Option: right and down make it larger, the top left corner stays.
            c.arrowKey(dx: 1, dy: 0, shift: true, option: true)
            c.arrowKey(dx: 0, dy: -1, shift: false, option: true)
            XCTAssertEqual(c.adjusted?.rect, CGRect(x: 401, y: 309, width: 330, height: 181))
            c.cancel()
        }
    }

    func testSpacePicksAWindowFromAnAdjustableSelection() async {
        let result = await adjusting { c in
            c.setWindows([w])
            c.toggleMode()
            XCTAssertEqual(c.mode, .window)
            c.toggleMode()
            XCTAssertEqual(c.mode, .area)
            XCTAssertEqual(c.adjusted?.rect, start, "the selection is still there")
            c.toggleMode()
            c.mouseDown(at: CGPoint(x: 150, y: 150), screenFrame: screen, displayID: 3)
        }
        XCTAssertEqual(result, .window(w))
    }

    func testDisplayChangeCancelsAnAdjustableSelection() async {
        let result = await adjusting { $0.screenParametersDidChange() }
        XCTAssertEqual(result, .cancelled)
    }

    func testCursorsOfAnAdjustableSelection() async {
        _ = await adjusting { c in
            XCTAssertEqual(c.place(of: CGPoint(x: 500, y: 400)), .inside)
            XCTAssertEqual(c.place(of: CGPoint(x: 400, y: 480)), .handle(.topLeft))
            XCTAssertEqual(c.place(of: CGPoint(x: 100, y: 100)), .outside)
            c.panelFrames = { [CGRect(x: 90, y: 90, width: 50, height: 50)] }
            XCTAssertEqual(c.place(of: CGPoint(x: 100, y: 100)), .panel)
            c.cancel()
        }
    }

    func testClickWithoutDragResolvesCancelled() async {
        let c = makeController()
        let task = Task { await c.select(mode: .area) }
        await Task.yield()
        c.mouseDown(at: CGPoint(x: 100, y: 700), screenFrame: screen, displayID: 3)
        c.mouseUp()
        let result = await task.value
        XCTAssertEqual(result, .cancelled)
    }

    func testWindowModeIgnoresClicksUntilWindowsArrive() async {
        let c = makeController()
        let task = Task { await c.select(mode: .window) }
        await Task.yield()
        c.mouseDown(at: CGPoint(x: 150, y: 150), screenFrame: screen, displayID: 3)
        XCTAssertNil(c.highlightedWindow)
        c.setWindows([w])
        c.mouseMoved(to: CGPoint(x: 150, y: 150))
        XCTAssertEqual(c.highlightedWindow, w)
        c.mouseDown(at: CGPoint(x: 150, y: 150), screenFrame: screen, displayID: 3)
        let result = await task.value
        XCTAssertEqual(result, .window(w))
    }

    func testSpaceTogglesMode() async {
        let c = makeController()
        let task = Task { await c.select(mode: .area) }
        await Task.yield()
        c.toggleMode(); XCTAssertEqual(c.mode, .window)
        c.toggleMode(); XCTAssertEqual(c.mode, .area)
        c.cancel(); _ = await task.value
    }
}
