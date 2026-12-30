import AppKit
import KeyboardShortcuts
import XCTest
@testable import NotBoringScreenshot

/// Where the two panels go beside a selection.
@MainActor
final class PanelPlacementTests: XCTestCase {
    private let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
    private let mode = CGSize(width: 300, height: 64), size = CGSize(width: 280, height: 64)

    private func place(_ selection: CGRect, on screen: CGRect? = nil) -> (mode: CGRect, size: CGRect) {
        PanelPlacement.frames(selection: selection, screen: screen ?? self.screen, mode: mode, size: size, gap: 12)
    }

    func testPanelsSitBelowByDefault() {
        let selection = CGRect(x: 400, y: 300, width: 600, height: 400)
        let f = place(selection)
        XCTAssertEqual(f.mode.maxY, 288); XCTAssertEqual(f.size.maxY, 288)
        XCTAssertEqual((f.mode.minX + f.size.maxX) / 2, 700, "centred on the selection as one group")
        XCTAssertGreaterThan(f.size.minX, f.mode.maxX, "side by side, the modes on the left")
        XCTAssertEqual(f.mode.size, mode); XCTAssertEqual(f.size.size, size)
    }

    func testPanelsGoAboveAtTheBottomEdge() {
        let f = place(CGRect(x: 400, y: 40, width: 600, height: 400))
        XCTAssertEqual(f.mode.minY, 452); XCTAssertEqual(f.size.minY, 452)
    }

    func testPanelsGoInsideWhenTheSelectionFillsTheScreen() {
        for selection in [screen, CGRect(x: 0, y: 30, width: 1440, height: 850)] {
            let f = place(selection)
            XCTAssertEqual(f.mode.minY, selection.minY + 12)
            XCTAssertTrue(selection.contains(f.mode) && selection.contains(f.size))
        }
    }

    func testPanelsStandInTwoRowsWhenTheScreenIsTooNarrow() {
        let narrow = CGRect(x: 100, y: 50, width: 500, height: 800)
        for (selection, isAbove) in [(CGRect(x: 200, y: 400, width: 300, height: 300), false), (CGRect(x: 200, y: 60, width: 300, height: 300), true), (narrow, false)] {
            let f = place(selection, on: narrow)
            XCTAssertTrue(narrow.contains(f.mode) && narrow.contains(f.size), "\(f)")
            XCTAssertEqual(f.mode.size, mode); XCTAssertEqual(f.size.size, size)
            XCTAssertEqual(f.mode.midX, f.size.midX, accuracy: 1); XCTAssertEqual(f.mode.minY - f.size.maxY, ChromeDrawing.modePanelsBetween, "the modes first")
            if isAbove { XCTAssertEqual(f.size.minY, selection.maxY + 12) } else if selection != narrow { XCTAssertEqual(f.mode.maxY, selection.minY - 12) }
        }
    }

    func testPanelsNeverLeaveTheScreen() {
        let second = CGRect(x: -1920, y: 200, width: 1920, height: 1080)
        for screen in [screen, second] {
            for x in [screen.minX, screen.midX, screen.maxX - 20] {
                for y in [screen.minY, screen.midY, screen.maxY - 20] {
                    for side in [CGSize(width: 20, height: 20), CGSize(width: screen.maxX - x, height: screen.maxY - y)] {
                        let f = place(CGRect(origin: CGPoint(x: x, y: y), size: side), on: screen)
                        XCTAssertTrue(screen.contains(f.mode) && screen.contains(f.size), "\(x) \(y) \(side): \(f)")
                        XCTAssertFalse(f.mode.intersects(f.size))
                    }
                }
            }
        }
    }

    // MARK: The record bar's stack

    private let stack = CGSize(width: 280, height: 188)

    private func stack(_ selection: CGRect, on screen: CGRect? = nil) -> CGRect {
        PanelPlacement.stackFrame(selection: selection, screen: screen ?? self.screen, size: stack, gap: 12, margin: 24)
    }

    func testAStackGoesInTheMiddleOfALargeSelection() {
        let selection = CGRect(x: 200, y: 200, width: 800, height: 600)
        let f = stack(selection)
        XCTAssertEqual(f.size, stack)
        XCTAssertEqual(f.midX, selection.midX); XCTAssertEqual(f.midY, selection.midY)
        // At least 24 points larger on every side, and no less.
        let least = CGRect(x: 400, y: 400, width: 280 + 48, height: 188 + 48)
        XCTAssertEqual(stack(least).midY, least.midY, "just large enough")
        for smaller in [CGRect(x: 400, y: 400, width: 280 + 47, height: 188 + 48), CGRect(x: 400, y: 400, width: 280 + 48, height: 188 + 47)] {
            XCTAssertEqual(stack(smaller).maxY, smaller.minY - 12, "\(smaller.size): below instead")
        }
    }

    func testAStackGoesBelowASmallSelection() {
        let selection = CGRect(x: 400, y: 400, width: 300, height: 200)
        let f = stack(selection)
        XCTAssertEqual(f.size, stack)
        XCTAssertEqual(f.maxY, selection.minY - 12); XCTAssertEqual(f.midX, selection.midX)
    }

    func testAStackGoesAboveWhenThereIsNoRoomBelow() {
        let selection = CGRect(x: 400, y: 20, width: 300, height: 200)
        let f = stack(selection)
        XCTAssertEqual(f.minY, selection.maxY + 12); XCTAssertEqual(f.midX, selection.midX)
    }

    func testAStackGoesBesideWhenThereIsNoRoomAboveOrBelow() {
        let left = CGRect(x: 400, y: 0, width: 200, height: 900)
        var f = stack(left)
        XCTAssertEqual(f.minX, left.maxX + 12, "right of it"); XCTAssertEqual(f.midY, left.midY)
        let atTheRight = CGRect(x: 1240, y: 0, width: 200, height: 900)
        f = stack(atTheRight)
        XCTAssertEqual(f.maxX, atTheRight.minX - 12, "left of it"); XCTAssertEqual(f.midY, atTheRight.midY)
    }

    func testAStackIsAlwaysWholeOnTheScreen() {
        let second = CGRect(x: -1920, y: 200, width: 1920, height: 1080)
        for screen in [screen, second] {
            let edge = ChromeDrawing.capturePanelSpacing
            let usable = screen.insetBy(dx: edge, dy: edge)
            var selections = [screen, screen.insetBy(dx: 100, dy: 0), screen.insetBy(dx: 0, dy: 100)]
            for x in [screen.minX, screen.maxX - 20] {
                for y in [screen.minY, screen.maxY - 20] {
                    selections.append(CGRect(x: x, y: y, width: 20, height: 20))
                    selections.append(CGRect(x: min(x, screen.maxX - 300), y: min(y, screen.maxY - 200), width: 300, height: 200))
                }
            }
            for selection in selections {
                let f = stack(selection, on: screen)
                XCTAssertEqual(f.size, stack)
                XCTAssertTrue(usable.contains(f), "\(selection): \(f)")
            }
        }
    }

    func testAStackGoesOverTheSelectionWhenNoSideHasRoom() {
        // Too narrow to hold it, too tall for above or below, too near both edges for beside.
        let screen = CGRect(x: 0, y: 0, width: 700, height: 600), selection = CGRect(x: 150, y: 0, width: 300, height: 600)
        let f = stack(selection, on: screen)
        XCTAssertEqual(f.size, stack)
        XCTAssertEqual(f.midX, selection.midX); XCTAssertEqual(f.midY, selection.midY, "over its middle")
    }

    func testAStackOnAScreenSmallerThanItKeepsItsSizeAndItsLowerLeftCorner() {
        let small = CGRect(x: 100, y: 50, width: 200, height: 150), edge = ChromeDrawing.capturePanelSpacing
        for selection in [small, CGRect(x: 150, y: 80, width: 40, height: 30)] {
            let f = stack(selection, on: small)
            XCTAssertEqual(f.size, stack, "never squeezed")
            XCTAssertEqual(f.origin, CGPoint(x: small.minX + edge, y: small.minY + edge), "the list, with the ways to record, stays on it")
        }
    }
}

/// All-In-One from the shortcut to the capture, with the real overlay and
/// panels (never shown under tests) and a fake capturer.
@MainActor
final class AllInOneTests: XCTestCase {
    private var tmp: URL!
    private var suiteName: String!
    private var settings: AppSettings!
    private var capturer: FakeCapturer!
    private var presenter: FakePresenter!
    private var permission: FakePermission!
    private var permissionUI: FakePermissionUI!
    private var pasteboard: NSPasteboard!
    private var key: FakeCancelKey!
    private var overlay: SelectionOverlayController!
    private var allInOne: AllInOneController!
    private var scrolling: FakeScrolling!
    private var coordinator: CaptureCoordinator!
    private var last: LastSelectionStore!
    /// The line-break choice of every picture handed over for its text.
    private var read: [Bool?] = []
    private let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
    private let half = CGRect(x: 288, y: 180, width: 864, height: 540)
    private let w1 = WindowInfo(id: 7, frame: CGRect(x: 0, y: 0, width: 100, height: 100), appName: "A", title: "T")

    override func setUp() async throws {
        tmp = try makeTempFolder("AllInOneTests")
        suiteName = "AllInOneTests.\(UUID().uuidString)"
        settings = AppSettings(defaults: UserDefaults(suiteName: suiteName)!)
        settings.saveFolder = tmp
        capturer = FakeCapturer()
        presenter = FakePresenter()
        permission = FakePermission(); permission.isGranted = true
        permissionUI = FakePermissionUI()
        pasteboard = makeTestPasteboard()
        key = FakeCancelKey()
        overlay = SelectionOverlayController(screens: { [] }, cancelKey: key)
        allInOne = AllInOneController(overlay: overlay)
        scrolling = FakeScrolling()
        let displays = FakeDisplays()
        last = LastSelectionStore(settings: settings, displays: displays)
        coordinator = CaptureCoordinator(
            capturer: capturer, permission: permission, permissionUI: permissionUI, selection: overlay, presenter: presenter,
            errors: FakeErrors(), store: CaptureStore(root: tmp.appendingPathComponent("Captures")), settings: settings,
            actions: CaptureActions(settings: settings, pasteboard: pasteboard, savePanel: FakeSavePanel()),
            currentDisplay: { (id: 1, frame: CGRect(x: 0, y: 0, width: 1440, height: 900)) },
            isControlDown: { false }, displays: displays, sound: FakeSound(), modifierFlags: { [] }, allInOne: allInOne, scrolling: scrolling,
            recognizeText: { [unowned self] _, lineBreaks in read.append(lineBreaks) })
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: tmp)
        UserDefaults().removePersistentDomain(forName: suiteName)
    }

    /// Opens All-In-One, runs `body` once it is up, and waits for the end.
    private func open(_ body: () throws -> Void) async rethrows {
        let task = Task { await coordinator.startAllInOne() }
        for _ in 0..<100 where !overlay.isAdjusting { await Task.yield() }
        XCTAssertTrue(overlay.isAdjusting)
        try body()
        // Esc is given back the moment the selection ends.
        if key.isEnabled { XCTFail("still open"); overlay.cancel() }
        await task.value
        XCTAssertFalse(overlay.isAdjusting, "taken down whatever happened")
        XCTAssertFalse(allInOne.isOpen)
    }

    private func press(_ characters: String, _ modifiers: NSEvent.ModifierFlags = [], keyCode: UInt16 = 0) {
        _ = overlay.onKey?(keyEvent(characters, modifiers, keyCode: keyCode))
    }

    private func local(_ r: CGRect) -> CGRect { Geometry.displayLocalRect(fromGlobal: r, screenFrame: screen) }

    func testReturnPerformsTheHighlightedMode() async {
        await open {
            XCTAssertEqual(allInOne.highlighted, .area, "Area, on opening")
            press("\r", keyCode: 36)
        }
        XCTAssertEqual(capturer.calls, [.rect(local(half), id: 1, showsCursor: false)])
        XCTAssertEqual(presenter.presented.first?.kind, .area)
        XCTAssertEqual(presenter.presented.first?.screenRect, half)

        await open {
            press("\t", keyCode: 48)
            XCTAssertEqual(allInOne.highlighted, .fullscreen)
            press("\u{19}", .shift, keyCode: 48)
            XCTAssertEqual(allInOne.highlighted, .area)
            press("\u{19}", .shift, keyCode: 48)
            XCTAssertEqual(allInOne.highlighted, AllInOneMode.allCases.last, "round the end")
            press("\t", keyCode: 48); press("\t", keyCode: 48)
            press("\r", keyCode: 36)
        }
        XCTAssertEqual(capturer.calls.last, .display(id: 1, showsCursor: false))
    }

    func testModeKeysPerform() async {
        settings.showCursorInFullscreen = true
        await open { press("f") }
        XCTAssertEqual(capturer.calls, [.display(id: 1, showsCursor: true)], "as Capture Fullscreen does, cursor and all")
        XCTAssertEqual(presenter.presented.last?.kind, .fullscreen)
        await open { press("A", .shift) }
        XCTAssertEqual(capturer.calls.last, .rect(local(half), id: 1, showsCursor: false))
        await open {
            XCTAssertEqual(overlay.onKey?(keyEvent("x")), false, "no such mode")
            XCTAssertEqual(overlay.onKey?(keyEvent("a", .command)), false)
            overlay.cancel()
        }
        XCTAssertEqual(capturer.calls.count, 2)
    }

    func testFullscreenTakesTheSelectionsDisplay() async {
        await open {
            overlay.mouseDown(at: CGPoint(x: 1500, y: 100), screenFrame: CGRect(x: 1440, y: 0, width: 800, height: 600), displayID: 2)
            overlay.mouseDragged(to: CGPoint(x: 1700, y: 300)); overlay.mouseUp()
            press("f")
        }
        XCTAssertEqual(capturer.calls, [.display(id: 2, showsCursor: false)])
        XCTAssertEqual(presenter.presented.last?.displayID, 2)
    }

    func testAModeButtonPerforms() async throws {
        try await open {
            let button = try XCTUnwrap(allInOne.modePanel.button(for: .area))
            button.performClick(nil)
        }
        XCTAssertEqual(capturer.calls, [.rect(local(half), id: 1, showsCursor: false)])
    }

    func testCommandCCopiesWithoutAThumbnail() async {
        settings.saveAfterCapture = true
        await open { press("c", .command) }
        XCTAssertEqual(capturer.calls.count, 1)
        XCTAssertNotNil(pasteboard.data(forType: .png))
        XCTAssertTrue(presenter.log.isEmpty, "no thumbnail")
        XCTAssertFalse((try? FileManager.default.contentsOfDirectory(atPath: tmp.path))?.contains { $0.hasPrefix("Screenshot") } ?? true)
    }

    func testControlWithAModeKeyCopiesOnly() async {
        await open { press("a", .control) }
        XCTAssertNotNil(pasteboard.data(forType: .png))
        XCTAssertTrue(presenter.log.isEmpty)
    }

    func testWindowSwitchesToPickingAWindow() async {
        settings.windowBackground = .transparent
        await open {
            overlay.setWindows([w1])
            press("w")
            XCTAssertEqual(overlay.mode, .window)
            XCTAssertFalse(allInOne.showsPanels, "out of the way while picking")
            overlay.toggleMode()
            XCTAssertTrue(allInOne.showsPanels); XCTAssertEqual(allInOne.highlighted, .area)
            press("w")
            overlay.mouseDown(at: CGPoint(x: 50, y: 50), screenFrame: screen, displayID: 1)
        }
        XCTAssertEqual(capturer.calls, [.window(id: 7, includeShadow: true)])
        XCTAssertEqual(presenter.presented.last?.kind, .window)
    }

    func testEscCancelsAndDoesNotRememberTheSelection() async {
        await open {
            overlay.updateAdjusted { $0.move(by: CGSize(width: 30, height: 0)) }
            key.press()
        }
        XCTAssertTrue(capturer.calls.isEmpty)
        XCTAssertNil(last.rect(for: 1, screenFrame: screen))
        XCTAssertFalse(key.isEnabled)
    }

    func testPerformRemembersTheSelection() async {
        let moved = half.offsetBy(dx: 30, dy: 0)
        for key in ["a", "f"] {
            settings.previousArea = nil
            await open {
                overlay.updateAdjusted { $0.beginAdjusting(moved, in: screen) }
                press(key)
            }
            XCTAssertEqual(last.rect(for: 1, screenFrame: screen), moved, key)
        }
        await open { XCTAssertEqual(overlay.adjusted?.rect, moved, "the next one opens there"); overlay.cancel() }
    }

    func testRememberOffStartsFromTheDefaultRect() async {
        last.remember(CGRect(x: 10, y: 10, width: 100, height: 100), display: 1)
        settings.rememberAllInOneSelection = false
        await open { XCTAssertEqual(overlay.adjusted?.rect, half, "60% of the screen, centred"); overlay.cancel() }
    }

    func testRememberLastSelectionIsStored() {
        XCTAssertTrue(settings.rememberAllInOneSelection, "on by default")
        settings.rememberAllInOneSelection = false
        XCTAssertFalse(AppSettings(defaults: UserDefaults(suiteName: suiteName)!).rememberAllInOneSelection)
    }

    func testTypingAWidthResizesTheSelection() async {
        await open {
            let panel = allInOne.sizePanel
            XCTAssertEqual(panel.width.field.stringValue, "864"); XCTAssertEqual(panel.height.field.stringValue, "540")
            panel.width.field.stringValue = "200"; panel.width.commit()
            XCTAssertEqual(overlay.adjusted?.rect?.width, 200)
            panel.height.field.stringValue = "99999"; panel.height.commit()
            XCTAssertEqual(overlay.adjusted?.rect?.height, 900); XCTAssertEqual(panel.height.field.stringValue, "900")
            panel.width.field.stringValue = "wide"; panel.width.commit()
            XCTAssertEqual(overlay.adjusted?.rect?.width, 200); XCTAssertEqual(panel.width.field.stringValue, "200", "put back")
            overlay.updateAdjusted { $0.setSize(width: 321, height: 123) }
            XCTAssertEqual(panel.width.field.stringValue, "321", "follows the selection"); XCTAssertEqual(panel.height.field.stringValue, "123")
            overlay.cancel()
        }
    }

    func testTheExpandButtonAndTheAspectMenu() async throws {
        try await open {
            let panel = allInOne.sizePanel
            panel.expand.performClick()
            XCTAssertEqual(overlay.adjusted?.rect, screen)
            XCTAssertTrue(screen.contains(allInOne.sizePanel.frame), "\(allInOne.sizePanel.frame)")
            panel.expand.performClick()
            XCTAssertEqual(overlay.adjusted?.rect, half)
            let menu = panel.aspect.menu()
            XCTAssertEqual(menu.items.map(\.title), ["Freeform", ""] + AspectLock.allCases.dropFirst().map(\.menuTitle))
            XCTAssertEqual(menu.items.first { $0.state == .on }?.title, "Freeform")
            try XCTUnwrap(menu.items[2] as? ActionMenuItem).fire()
            XCTAssertEqual(overlay.adjusted?.rect?.size, CGSize(width: 540, height: 540))
            XCTAssertEqual(panel.aspect.menu().items.first { $0.state == .on }?.title, "1 : 1 (Square)")
            overlay.cancel()
        }
    }

    func testEveryModeHasAButtonAndAKeyOfItsOwn() {
        XCTAssertEqual(AllInOneMode.groups.flatMap { $0 }, AllInOneMode.allCases)
        for mode in AllInOneMode.allCases {
            XCTAssertNotNil(allInOne.modePanel.button(for: mode), mode.title)
            XCTAssertNotNil(Icon.image(mode.role, mode.title, for: .mode))
        }
        XCTAssertEqual(Set(AllInOneMode.allCases.map(\.key)).count, AllInOneMode.allCases.count)
        XCTAssertEqual(AllInOneMode.allCases.map(\.title), ["Area", "Fullscreen", "Window", "Scrolling", "Timer", "OCR", "Recording"])
    }

    func testAllInOneScrollingStartsWithTheSelection() async throws {
        let moved = half.offsetBy(dx: 30, dy: 0)
        scrolling.image = CapturedImage(image: makeTestImage(width: 20, height: 400), scale: 2)
        var wasUp = false
        scrolling.whileCapturing = { [unowned self] in wasUp = overlay.isAdjusting }
        await open {
            overlay.updateAdjusted { $0.beginAdjusting(moved, in: screen) }
            press("s")
        }
        XCTAssertEqual(scrolling.areas.map { $0?.rect }, [moved], "nothing is asked again")
        XCTAssertTrue(wasUp, "it takes the overlay down once its own is up, so the screen does not flash")
        XCTAssertEqual(capturer.calls, []); XCTAssertEqual(presenter.presented.map(\.pixelSize), [CGSize(width: 20, height: 400)])
        XCTAssertEqual(last.rect(for: 1, screenFrame: screen), moved, "remembered, as for every mode")

        try await open { try XCTUnwrap(allInOne.modePanel.button(for: .scrolling)).performClick(nil) }
        XCTAssertEqual(scrolling.count, 2)
    }

    func testControlWithScrollingCopiesOnly() async {
        scrolling.image = CapturedImage(image: makeTestImage(width: 20, height: 400), scale: 2)
        await open { press("s", .control) }
        XCTAssertEqual(scrolling.count, 1)
        XCTAssertNotNil(pasteboard.data(forType: .png)); XCTAssertTrue(presenter.log.isEmpty, "no thumbnail")
    }

    func testOCRReadsTheSelectionAndKeepsNoCapture() async throws {
        await open { press("o") }
        try await open { try XCTUnwrap(allInOne.modePanel.button(for: .ocr)).performClick(nil) }
        XCTAssertEqual(capturer.calls, Array(repeating: .rect(local(half), id: 1, showsCursor: false), count: 2))
        XCTAssertEqual(read.count, 2); XCTAssertEqual(read, [nil, nil], "line breaks as set")
        XCTAssertEqual(presenter.log, [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: tmp.appendingPathComponent("Captures").path), "no session file")
        XCTAssertEqual(last.rect(for: 1, screenFrame: screen), half, "the selection is remembered, as for every mode")
    }

    func testThePanelsNeverAppearInCaptures() {
        for panel in [allInOne.modePanel, allInOne.sizePanel] as [NSPanel] {
            XCTAssertFalse(CaptureVisibility.appearsInCaptures(panel))
            XCTAssertFalse(panel is AppearsInCaptures); XCTAssertFalse(panel.styleMask.contains(.titled))
            XCTAssertTrue(panel.styleMask.contains(.nonactivatingPanel))
            XCTAssertGreaterThan(panel.level.rawValue, NSWindow.Level.screenSaver.rawValue, "above the overlay")
        }
        XCTAssertFalse(allInOne.modePanel.canBecomeKey, "the overlay keeps the keyboard")
        XCTAssertTrue(allInOne.sizePanel.canBecomeKey)
    }

    func testAWithheldPermissionShowsTheGuide() async {
        permission.isGranted = false
        await coordinator.startAllInOne()
        XCTAssertEqual(permissionUI.showCount, 1); XCTAssertFalse(overlay.isAdjusting)
    }

    func testASecondRequestWhileOpenIsIgnored() async {
        await open {
            Task { await coordinator.startAllInOne() }
            overlay.cancel()
        }
        XCTAssertTrue(capturer.calls.isEmpty)
    }

    // MARK: The "5" key moves

    private let five = KeyboardShortcuts.Shortcut(.five, modifiers: [.option, .shift])

    func testOldDefaultWindowShortcutMovesToAllInOne() {
        XCTAssertEqual(KeyboardShortcuts.Name.allInOne.initialShortcut, five)
        XCTAssertNil(KeyboardShortcuts.Name.captureWindow.initialShortcut)

        var store = FakeShortcutStore()
        store.setShortcut(five, for: .captureWindow)
        store.setShortcut(nil, for: .allInOne)
        AllInOneShortcut.moveFromWindow(in: store, settings: settings)
        XCTAssertNil(store.shortcut(for: .captureWindow)); XCTAssertEqual(store.shortcut(for: .allInOne), five)
        // Once: putting it back on Window by hand is respected.
        store.setShortcut(five, for: .captureWindow); store.setShortcut(nil, for: .allInOne)
        AllInOneShortcut.moveFromWindow(in: store, settings: settings)
        XCTAssertEqual(store.shortcut(for: .captureWindow), five); XCTAssertNil(store.shortcut(for: .allInOne))

        // A customised Window shortcut is untouched.
        func fresh() -> AppSettings { AppSettings(defaults: UserDefaults(suiteName: suiteName + UUID().uuidString)!) }
        let own = KeyboardShortcuts.Shortcut(.six, modifiers: [.option, .shift])
        store = FakeShortcutStore()
        store.setShortcut(own, for: .captureWindow)
        AllInOneShortcut.moveFromWindow(in: store, settings: fresh())
        XCTAssertEqual(store.shortcut(for: .captureWindow), own); XCTAssertEqual(store.shortcut(for: .allInOne), five)

        // Another action already on ⌥⇧5 keeps it; All-In-One starts without one.
        store = FakeShortcutStore()
        store.setShortcut(own, for: .captureWindow); store.setShortcut(five, for: .pinLastScreenshot)
        AllInOneShortcut.moveFromWindow(in: store, settings: fresh())
        XCTAssertEqual(store.shortcut(for: .pinLastScreenshot), five); XCTAssertNil(store.shortcut(for: .allInOne))
    }
}
