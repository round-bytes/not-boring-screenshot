import AppKit
import KeyboardShortcuts
import XCTest
@testable import NotBoringScreenshot

/// The welcome guide's Try it step, reopening it, and its wiring.
@MainActor
final class OnboardingFlowTests: XCTestCase {
    private var suiteName: String!
    private var settings: AppSettings!
    private var permission: FakePermission!
    private var store: FakeShortcutStore!
    private var system: FakeSystemShortcuts!
    private var model: OnboardingModel!

    override func setUp() async throws {
        suiteName = "OnboardingFlowTests.\(UUID().uuidString)"
        settings = AppSettings(defaults: UserDefaults(suiteName: suiteName)!)
        permission = FakePermission()
        permission.isGranted = true
        store = FakeShortcutStore()
        system = FakeSystemShortcuts()
        model = OnboardingModel(permission: permission, settings: settings, shortcuts: store, systemShortcuts: system)
    }

    override func tearDown() async throws {
        UserDefaults().removePersistentDomain(forName: suiteName)
    }

    func testAnyPresentedCaptureCompletesTryIt() {
        model.start(at: .tryIt)
        XCTAssertFalse(model.tryItDone)
        XCTAssertEqual(model.continueTitle, "Skip")
        XCTAssertTrue(model.canContinue, "Skip always works")
        model.captureWasPresented()
        XCTAssertTrue(model.tryItDone)
        XCTAssertEqual(model.continueTitle, "Continue")
        XCTAssertEqual(model.step, .tryIt, "the user moves on when ready")
    }

    func testCaptureElsewhereDoesNotMoveTheStep() {
        model.start(at: .welcome)
        model.captureWasPresented()
        XCTAssertEqual(model.step, .welcome)
        XCTAssertFalse(model.tryItDone)
        model.windowClosed()
        model.captureWasPresented()                              // guide closed
        XCTAssertFalse(model.tryItDone)
    }

    func testTryItShowsTheUsersActualShortcut() {
        model.start(at: .tryIt)
        XCTAssertEqual(model.tryItShortcut, "⌥⇧4", "the factory default")
        model.start(at: .shortcuts)
        model.choose(.replaceSystem)
        system.state = SystemShortcutState(fullscreenFree: true, areaFree: true)
        model.refresh()
        model.advance()
        XCTAssertEqual(model.step, .tryIt)
        XCTAssertEqual(model.tryItShortcut, "⇧⌘4")
    }

    func testTryItFallsBackToTheMenuWhenNoShortcutIsSet() {
        store.setShortcut(nil, for: .captureArea)
        model.start(at: .tryIt)
        XCTAssertNil(model.tryItShortcut, "the step points to the menu bar icon instead")
    }

    func testWelcomeGuideMenuItemSymbolResolves() {
        let entry = StatusMenuLayout.entries.first { $0.title == "Welcome Guide…" }
        let symbol = try? XCTUnwrap(entry?.symbol)
        XCTAssertEqual(symbol, "sparkles")
        XCTAssertNotNil(NSImage(systemSymbolName: "sparkles", accessibilityDescription: nil))
        let titles = StatusMenuLayout.entries.compactMap(\.title)
        XCTAssertEqual(titles.firstIndex(of: "Welcome Guide…").map { $0 + 1 }, titles.firstIndex(of: "Settings…"),
                       "in the group with Settings")
    }

    /// An existing user's path: the old first run is complete and the permission is
    /// granted; Welcome Guide… must show the whole sequence.
    func testReopenedGuideStartsAtWelcomeAndIsNavigable() {
        settings.hasCompletedOnboarding = true
        XCTAssertFalse(OnboardingModel.shouldShowAtLaunch(settings: settings))
        model.reopen()
        var seen: [OnboardingStep] = [model.step]
        while model.step != .finish {
            XCTAssertTrue(model.canContinue, "\(model.step) can be passed")
            model.advance()
            seen.append(model.step)
        }
        XCTAssertEqual(seen, OnboardingStep.allCases)
        XCTAssertNil(model.shortcutChoice, "nothing had to be chosen")
        XCTAssertFalse(model.needsRelaunch, "granted before launch: plain Continue on the permission step")
        model.finish()
        XCTAssertNil(settings.onboardingStep)
        XCTAssertTrue(settings.hasCompletedOnboarding)
    }

    func testASecondWalkStartsFresh() {
        model.start(at: .tryIt)
        model.captureWasPresented()
        model.windowClosed()
        model.reopen()
        model.start(at: .shortcuts, freelyNavigable: true)
        XCTAssertFalse(model.tryItDone, "no capture yet in this walk")
        model.choose(.replaceSystem)
        XCTAssertTrue(model.canContinue)
        XCTAssertFalse(model.showsContinueAnyway, "Continue is already enabled in a reopened guide")
    }

    func testClosingTheWindowKeepsProgress() {
        let controller = OnboardingWindowController(model: model, onOpen: {}, onClose: {}, relaunch: {}, openKeyboardSettings: {})
        model.start(at: .shortcuts)
        controller.windowWillClose(Notification(name: NSWindow.willCloseNotification))
        XCTAssertEqual(settings.onboardingStep, .shortcuts)
        XCTAssertFalse(settings.hasCompletedOnboarding)
        XCTAssertFalse(model.isActive)
        XCTAssertTrue(OnboardingModel.shouldShowAtLaunch(settings: settings))
    }

    func testEveryStepSymbolResolves() {
        let symbols = OnboardingStep.allCases.map(\.symbol) + TryItLegend.rows.map(\.symbol) + ["checkmark.circle"]
        for symbol in symbols {
            XCTAssertNotNil(NSImage(systemSymbolName: symbol, accessibilityDescription: nil), "missing SF Symbol \(symbol)")
        }
        XCTAssertNotNil(NSImage(named: "MenuBarIcon"), "the Finish step shows the menu bar glyph")
    }

    func testTryItWindowStepsAsideToTheTopRightCorner() {
        let origin = OnboardingWindowController.cornerOrigin(windowSize: CGSize(width: 560, height: 400),
                                                             visibleFrame: CGRect(x: 0, y: 0, width: 1440, height: 875))
        XCTAssertEqual(origin, CGPoint(x: 1440 - 560 - 20, y: 875 - 400 - 20))
    }

    func testAStepOfAnotherHeightKeepsTheTopLeftCorner() {
        let current = CGRect(x: 300, y: 200, width: 560, height: 400)
        let taller = TopAnchoredWindow.keepingTopLeft(current: current,
                                                      requested: CGRect(x: 300, y: 200, width: 560, height: 520))
        XCTAssertEqual(taller, CGRect(x: 300, y: 80, width: 560, height: 520), "top edge stays at y = 600")
        let moved = TopAnchoredWindow.keepingTopLeft(current: current,
                                                     requested: CGRect(x: 10, y: 20, width: 560, height: 520))
        XCTAssertEqual(moved, CGRect(x: 10, y: 20, width: 560, height: 520), "an explicit move is followed")

        // The real window, never ordered front: a content size change keeps the top edge.
        let window = TopAnchoredWindow(contentRect: CGRect(x: -20_000, y: -20_000, width: 560, height: 400),
                                       styleMask: [.titled, .closable], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let top = window.frame.maxY
        let left = window.frame.minX
        window.setContentSize(CGSize(width: 560, height: 300))
        XCTAssertEqual(window.frame.maxY, top, accuracy: 0.5)
        XCTAssertEqual(window.frame.minX, left, accuracy: 0.5)
        window.setContentSize(CGSize(width: 560, height: 480))
        XCTAssertEqual(window.frame.maxY, top, accuracy: 0.5)
        XCTAssertFalse(window.isVisible)
    }

    func testOnlyTryItMovesTheWindowAndLeavingItPutsItBack() {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 875)
        let frame = CGRect(x: 300, y: 200, width: 560, height: 400)        // top-left (300, 600)

        let plain = OnboardingWindowController.placement(from: .permission, to: .shortcuts, frame: frame,
                                                         visibleFrame: screen, savedTopLeft: nil)
        XCTAssertNil(plain.origin, "other steps leave the window where it is")

        let enter = OnboardingWindowController.placement(from: .shortcuts, to: .tryIt, frame: frame,
                                                         visibleFrame: screen, savedTopLeft: nil)
        XCTAssertEqual(enter.origin, CGPoint(x: 1440 - 560 - 20, y: 875 - 400 - 20))
        XCTAssertEqual(enter.savedTopLeft, CGPoint(x: 300, y: 600))

        // In the corner the step grew to 460 points; Finish is 380 points tall.
        let corner = CGRect(x: 860, y: 375, width: 560, height: 380)
        let leave = OnboardingWindowController.placement(from: .tryIt, to: .finish, frame: corner,
                                                         visibleFrame: screen, savedTopLeft: enter.savedTopLeft)
        XCTAssertEqual(leave.origin, CGPoint(x: 300, y: 600 - 380), "the top-left corner is back where it was")
        XCTAssertNil(leave.savedTopLeft)

        let back = OnboardingWindowController.placement(from: .tryIt, to: .shortcuts, frame: corner,
                                                        visibleFrame: screen, savedTopLeft: CGPoint(x: 300, y: 600))
        XCTAssertEqual(back.origin, CGPoint(x: 300, y: 220), "Back from Try it returns too")
    }

    func testThePutBackWindowStaysOnScreen() {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 875)
        let size = CGSize(width: 560, height: 500)
        XCTAssertEqual(OnboardingWindowController.returnOrigin(topLeft: CGPoint(x: 1200, y: 300), size: size,
                                                               visibleFrame: screen),
                       CGPoint(x: 1440 - 560, y: 0), "pulled left and up so it fits")
        XCTAssertEqual(OnboardingWindowController.returnOrigin(topLeft: CGPoint(x: -50, y: 2000), size: size,
                                                               visibleFrame: screen),
                       CGPoint(x: 0, y: 875 - 500))
    }

    func testAPresentedCaptureReachesTheGuide() throws {
        let tmp = try makeTempFolder("OnboardingFlowTests")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let env = AppEnvironment(settings: settings, permission: permission)
        env.onboarding.start(at: .tryIt)
        let file = tmp.appendingPathComponent("c.png")
        try ImageFileWriter.writePNG(makeTestImage(), scale: 1, to: file)
        let capture = Capture(id: UUID(), fileURL: file, pixelSize: CGSize(width: 20, height: 10), scale: 1, kind: .area,
                              screenRect: nil, displayID: CGMainDisplayID(), createdAt: Date(), savedURL: nil)
        env.present(capture)
        XCTAssertTrue(env.onboarding.tryItDone)
        XCTAssertTrue(env.quickAccess.contains(id: capture.id))
        env.closeAllOverlays()
    }
}

/// The guide window itself, never ordered front: a step of another height
/// resizes it through its hosting controller, and the top-left stays put.
@MainActor
final class OnboardingWindowPlacementTests: XCTestCase {
    func testTheHostingResizeKeepsTheTopLeftCorner() async throws {
        let suite = "OnboardingWindowPlacementTests.\(UUID().uuidString)"
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: UserDefaults(suiteName: suite)!)
        let permission = FakePermission()
        permission.isGranted = true
        let model = OnboardingModel(permission: permission, settings: settings, shortcuts: FakeShortcutStore(),
                                    systemShortcuts: FakeSystemShortcuts())
        let controller = OnboardingWindowController(model: model, onOpen: {}, onClose: {}, relaunch: {},
                                                    openKeyboardSettings: {})
        let window = try XCTUnwrap(controller.window)
        model.start(at: .welcome, freelyNavigable: true)
        try await Task.sleep(nanoseconds: 300_000_000)
        window.setFrameOrigin(CGPoint(x: -20_000, y: -20_000))
        let before = window.frame

        // Welcome → Allow Screen Recording → Choose your keys (Try it is
        // the one step that moves the window; it is covered by the
        // placement arithmetic tests).
        var heights: Set<CGFloat> = [before.height]
        for _ in 0..<2 {
            model.advance()
            try await Task.sleep(nanoseconds: 300_000_000)
            heights.insert(window.frame.height)
            XCTAssertEqual(window.frame.maxY, before.maxY, accuracy: 0.5, "top edge at \(model.step)")
            XCTAssertEqual(window.frame.minX, before.minX, accuracy: 0.5, "left edge at \(model.step)")
        }
        XCTAssertEqual(model.step, .shortcuts)
        XCTAssertGreaterThan(heights.count, 1, "the steps resized the window, so the check above means something")
        XCTAssertFalse(window.isVisible)
        controller.close()
    }
}
