import Carbon.HIToolbox
import KeyboardShortcuts
import XCTest
@testable import NotBoringScreenshot

final class FakeChordRegistrar: ChordRegistering {
    private(set) var registered: [(keyCode: Int, modifiers: Int, action: () -> Void)] = []
    private(set) var registerCount = 0

    func register(_ chords: [(keyCode: Int, modifiers: Int, action: () -> Void)]) {
        registered = chords
        registerCount += 1
    }
}

@MainActor
final class ControlCopyShortcutsTests: XCTestCase {
    private typealias Shortcut = KeyboardShortcuts.Shortcut

    func testEveryAssignedShortcutGetsAControlVariant() {
        let chords = ControlCopyChords.chords(for: [
            (.captureArea, Shortcut(.four, modifiers: [.command, .shift])),
            (.captureFullscreen, Shortcut(.three, modifiers: [.option, .shift])),
            (.capturePreviousArea, nil),
        ])
        XCTAssertEqual(chords, [
            .init(name: .captureArea, keyCode: kVK_ANSI_4, modifiers: cmdKey | shiftKey | controlKey),
            .init(name: .captureFullscreen, keyCode: kVK_ANSI_3, modifiers: optionKey | shiftKey | controlKey),
        ])
    }

    func testAShortcutThatAlreadyHasControlGetsNone() {
        let chords = ControlCopyChords.chords(for: [(.captureArea, Shortcut(.four, modifiers: [.control, .shift]))])
        XCTAssertEqual(chords, [])
    }

    func testTheUsersOwnShortcutWinsOverAVariant() {
        // ⌃⌥⇧4 is the user's window shortcut, so area (⌥⇧4) gets no variant.
        let chords = ControlCopyChords.chords(for: [
            (.captureArea, Shortcut(.four, modifiers: [.option, .shift])),
            (.captureWindow, Shortcut(.four, modifiers: [.control, .option, .shift])),
        ])
        XCTAssertEqual(chords, [])
    }

    func testTwoNamesOnTheSameKeysRegisterOneVariant() {
        let same = Shortcut(.four, modifiers: [.option, .shift])
        let chords = ControlCopyChords.chords(for: [(.captureArea, same), (.captureWindow, same)])
        XCTAssertEqual(chords.map(\.name), [.captureArea])
    }

    func testPressingAVariantRunsThatCapturesAction() {
        let registrar = FakeChordRegistrar()
        let keys = ControlCopyShortcuts(registrar: registrar, shortcuts: {
            [(.captureArea, Shortcut(.four, modifiers: [.command, .shift])), (.captureWindow, Shortcut(.five, modifiers: [.command, .shift]))]
        })
        var fired: [String] = []
        keys.start([.captureArea: { fired.append("area") }, .captureWindow: { fired.append("window") }])
        XCTAssertEqual(registrar.registered.count, 2)
        registrar.registered[1].action()
        registrar.registered[0].action()
        XCTAssertEqual(fired, ["window", "area"])
    }

    func testVariantsFollowAChangedShortcut() {
        let registrar = FakeChordRegistrar()
        var area: Shortcut? = Shortcut(.four, modifiers: [.option, .shift])
        let keys = ControlCopyShortcuts(registrar: registrar, shortcuts: { [(.captureArea, area)] })
        keys.start([.captureArea: {}])
        XCTAssertEqual(registrar.registered.first?.modifiers, optionKey | shiftKey | controlKey)

        keys.sync()
        XCTAssertEqual(registrar.registerCount, 1, "nothing changed, nothing registered again")

        area = Shortcut(.four, modifiers: [.command, .shift])
        keys.sync()
        XCTAssertEqual(registrar.registerCount, 2)
        XCTAssertEqual(registrar.registered.first?.modifiers, cmdKey | shiftKey | controlKey)

        area = nil
        keys.sync()
        XCTAssertEqual(registrar.registered.count, 0)
    }

    func testCopyShortcutIsCopyOnlyWhateverControlDoes() {
        XCTAssertTrue(CaptureTrigger.copyShortcut.isCopyOnly(controlDown: false, pressedAfterOverlay: false))
        XCTAssertTrue(CaptureTrigger.copyShortcut.isCopyOnly(controlDown: true, pressedAfterOverlay: false))
        XCTAssertFalse(CaptureTrigger.shortcut(includesControl: false).isCopyOnly(controlDown: false, pressedAfterOverlay: false))
    }
}

/// The Control variants step aside while a shortcut may be being recorded
/// (Settings is key) and while the status menu is open.
@MainActor
final class ControlVariantPauseTests: XCTestCase {
    private typealias Shortcut = KeyboardShortcuts.Shortcut
    private var suiteName: String!
    private var registrar: FakeChordRegistrar!
    private var env: AppEnvironment!

    override func setUp() async throws {
        suiteName = "ControlVariantPauseTests.\(UUID().uuidString)"
        let settings = AppSettings(defaults: UserDefaults(suiteName: suiteName)!)
        settings.hasCompletedOnboarding = true
        env = AppEnvironment(settings: settings, permission: FakePermission())
        registrar = FakeChordRegistrar()
        env.controlCopy = ControlCopyShortcuts(registrar: registrar, shortcuts: {
            [(.captureArea, Shortcut(.four, modifiers: [.command, .shift])), (.captureWindow, Shortcut(.five, modifiers: [.command, .shift]))]
        })
        env.controlCopy.start([.captureArea: {}, .captureWindow: {}])
    }

    override func tearDown() async throws {
        env = nil
        UserDefaults().removePersistentDomain(forName: suiteName)
    }

    func testPausingUnregistersAndResumingRegistersAgain() {
        let keys = env.controlCopy
        XCTAssertEqual(registrar.registered.count, 2)
        keys.isPaused = true
        XCTAssertEqual(registrar.registered.count, 0, "every variant is taken away")
        XCTAssertEqual(registrar.registerCount, 2)
        keys.sync()
        keys.isPaused = true
        XCTAssertEqual(registrar.registerCount, 2, "a change to the shortcuts while paused registers nothing")
        keys.isPaused = false
        XCTAssertEqual(registrar.registered.count, 2, "the same variants come back")
        XCTAssertEqual(registrar.registerCount, 3)
    }

    func testSettingsWindowBecomingKeyPausesTheVariants() throws {
        let controller = env.settingsWindow
        let window = try XCTUnwrap(controller.window)
        // The window is never ordered front under the test runner, so the
        // delegate is told directly what AppKit would tell it.
        controller.windowDidBecomeKey(Notification(name: NSWindow.didBecomeKeyNotification, object: window))
        XCTAssertTrue(env.controlCopy.isPaused)
        XCTAssertEqual(registrar.registered.count, 0)
        controller.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification, object: window))
        XCTAssertFalse(env.controlCopy.isPaused)
        XCTAssertEqual(registrar.registered.count, 2)

        controller.windowDidBecomeKey(Notification(name: NSWindow.didBecomeKeyNotification, object: window))
        controller.windowWillClose(Notification(name: NSWindow.willCloseNotification, object: window))
        XCTAssertFalse(env.controlCopy.isPaused, "closing gives them back")
    }

    func testStatusMenuPausesTheVariantsWhileOpen() throws {
        let menuController = StatusMenuController(actions: env, settings: env.settings, host: FakeStatusItemHost(),
                                                  iconWasHidden: {})
        let menu = NSMenu()
        menuController.menuWillOpen(menu)
        XCTAssertTrue(env.controlCopy.isPaused)
        menuController.menuDidClose(menu)
        XCTAssertFalse(env.controlCopy.isPaused)
        XCTAssertEqual(registrar.registered.count, 2)

        // The menu closing while Settings is still key keeps them away.
        let settings = env.settingsWindow
        let window = try XCTUnwrap(settings.window)
        settings.windowDidBecomeKey(Notification(name: NSWindow.didBecomeKeyNotification, object: window))
        menuController.menuWillOpen(menu)
        menuController.menuDidClose(menu)
        XCTAssertTrue(env.controlCopy.isPaused, "Settings is still key")
        settings.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification, object: window))
        XCTAssertFalse(env.controlCopy.isPaused)
    }
}
