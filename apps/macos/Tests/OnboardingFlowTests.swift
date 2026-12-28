import AppKit
import KeyboardShortcuts
import XCTest
@testable import NotBoringScreenshot

/// Reopening the welcome guide, and its window.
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

    func testTheLastScreenShowsTheUsersActualShortcut() {
        XCTAssertEqual(model.shortcutText(for: .captureArea), "⌥⇧4", "the factory default")
        model.start(at: .defaultTool)
        model.choose(.replaceSystem)
        system.state = SystemShortcutState(fullscreenFree: true, areaFree: true)
        model.refresh()
        XCTAssertEqual(model.shortcutText(for: .captureArea), "⇧⌘4")
        store.setShortcut(nil, for: .captureArea)
        XCTAssertNil(model.shortcutText(for: .captureArea))
    }

    func testTheWelcomeGuideIsBesideSettingsInTheMenu() {
        let titles = StatusMenuLayout.entries.compactMap(\.title)
        XCTAssertEqual(titles.firstIndex(of: "Welcome Guide…").map { $0 + 1 }, titles.firstIndex(of: "Settings…"),
                       "just before Settings")
    }

    /// An existing user's path: the old first run is complete and the permission is
    /// granted; Welcome Guide… must show the whole sequence.
    func testReopenedGuideStartsAtWelcomeAndIsNavigable() {
        settings.hasCompletedOnboarding = true
        XCTAssertFalse(OnboardingModel.shouldShowAtLaunch(settings: settings))
        model.reopen()
        var seen: [OnboardingStep] = [model.step]
        while model.step != .ready {
            XCTAssertTrue(model.canContinue, "\(model.step) can be passed")
            model.advance()
            seen.append(model.step)
        }
        XCTAssertEqual(seen, [.welcome, .defaultTool, .desktopIcons, .cloud, .tweak, .ready], "granted before launch")
        XCTAssertNil(model.shortcutChoice, "nothing had to be chosen")
        model.finish()
        XCTAssertNil(settings.onboardingStep)
        XCTAssertTrue(settings.hasCompletedOnboarding)
    }

    func testASecondWalkStartsFresh() {
        model.start(at: .defaultTool)
        model.choose(.alongside)
        model.windowClosed()
        model.reopen()
        XCTAssertNil(model.shortcutChoice)
    }

    func testClosingTheWindowKeepsProgress() {
        let controller = OnboardingWindowController(model: model, onOpen: {}, onClose: {}, relaunch: {}, openKeyboardSettings: {})
        model.start(at: .defaultTool)
        controller.windowWillClose(Notification(name: NSWindow.willCloseNotification))
        XCTAssertEqual(settings.onboardingStep, .defaultTool)
        XCTAssertFalse(settings.hasCompletedOnboarding)
        XCTAssertFalse(model.isActive)
        XCTAssertTrue(OnboardingModel.shouldShowAtLaunch(settings: settings))
    }

    func testTheGuidesSymbolsResolve() {
        for symbol in ["rectangle.dashed.badge.record", "keyboard.fill", "command", "checkmark", "arrow.turn.down.right", "cloud.fill", "arrow.up", "gearshape.fill", "checkmark.circle",
                       "folder.fill", "photo.fill", "wifi", "battery.75percent", "magnifyingglass", "switch.2"] {
            XCTAssertNotNil(NSImage(systemSymbolName: symbol, accessibilityDescription: nil), "missing SF Symbol \(symbol)")
        }
        XCTAssertNotNil(NSImage(named: "MenuBarIcon"), "the last screen shows the menu bar glyph")
    }
}

/// The guide window itself, never ordered front: one size on every screen.
@MainActor
final class OnboardingWindowTests: XCTestCase {
    func testEveryScreenHasTheSameWindow() async throws {
        let suite = "OnboardingWindowTests.\(UUID().uuidString)"
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: UserDefaults(suiteName: suite)!)
        let permission = FakePermission()
        let model = OnboardingModel(permission: permission, settings: settings, shortcuts: FakeShortcutStore(),
                                    systemShortcuts: FakeSystemShortcuts())
        let controller = OnboardingWindowController(model: model, onOpen: {}, onClose: {}, relaunch: {},
                                                    openKeyboardSettings: {})
        let window = try XCTUnwrap(controller.window)
        XCTAssertEqual(window.frame.size, CGSize(width: 500, height: 530))
        XCTAssertTrue(window.styleMask.contains([.closable, .miniaturizable, .fullSizeContentView]))
        XCTAssertFalse(window.styleMask.contains(.resizable))
        XCTAssertEqual(window.titleVisibility, .hidden)
        for step in OnboardingStep.allCases {
            model.start(at: step)
            try await Task.sleep(nanoseconds: 100_000_000)
            XCTAssertEqual(window.frame.size, CGSize(width: 500, height: 530), "at \(step)")
        }
        XCTAssertFalse(window.isVisible)
        controller.close()
    }
}
