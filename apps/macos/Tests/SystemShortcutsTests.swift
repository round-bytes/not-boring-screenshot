import Carbon
import KeyboardShortcuts
import XCTest
@testable import NotBoringScreenshot

/// The shortcut steps: the app takes ⇧⌘3 and ⇧⌘4 only once macOS has let
/// go of them, and never over a shortcut the user recorded.
@MainActor
final class SystemShortcutsTests: XCTestCase {
    private var suiteName: String!
    private var settings: AppSettings!
    private var permission: FakePermission!
    private var store: FakeShortcutStore!
    private var system: FakeSystemShortcuts!
    private var model: OnboardingModel!

    override func setUp() async throws {
        suiteName = "SystemShortcutsTests.\(UUID().uuidString)"
        settings = AppSettings(defaults: UserDefaults(suiteName: suiteName)!)
        permission = FakePermission()
        permission.isGranted = true
        store = FakeShortcutStore()
        system = FakeSystemShortcuts()
        model = OnboardingModel(permission: permission, settings: settings, shortcuts: store, systemShortcuts: system)
        model.start(at: .defaultTool)
    }

    override func tearDown() async throws {
        UserDefaults().removePersistentDomain(forName: suiteName)
    }

    private let shiftCommand3 = KeyboardShortcuts.Shortcut(.three, modifiers: [.command, .shift])
    private let shiftCommand4 = KeyboardShortcuts.Shortcut(.four, modifiers: [.command, .shift])

    private let free = SystemShortcutState(fullscreenFree: true, areaFree: true)

    private func initial(_ name: KeyboardShortcuts.Name) -> KeyboardShortcuts.Shortcut? { name.initialShortcut }

    func testBothKeysFreeAreClaimed() {
        model.choose(.replaceSystem)
        XCTAssertFalse(model.areSystemKeysTaken, "macOS still holds them")
        XCTAssertTrue(settings.wantsSystemShortcuts)
        system.state = free
        model.refresh()
        XCTAssertEqual(store.shortcut(for: .captureFullscreen), shiftCommand3)
        XCTAssertEqual(store.shortcut(for: .captureArea), shiftCommand4)
        XCTAssertTrue(model.areSystemKeysTaken)
        XCTAssertFalse(settings.wantsSystemShortcuts, "nothing left to wait for")
    }

    func testKeysAlreadyFreeAreTakenAtOnceAndNeedNoInstructions() {
        system.state = free
        model.choose(.replaceSystem)
        XCTAssertEqual(store.shortcut(for: .captureArea), shiftCommand4)
        model.advance()
        XCTAssertEqual(model.step, .desktopIcons, "no System Settings instructions, and login was already asked")
    }

    func testHeldKeysBringTheInstructions() {
        model.choose(.replaceSystem)
        model.advance()
        XCTAssertEqual(model.step, .systemKeys)
        XCTAssertTrue(model.canContinue, "I’ll do it later is always a way on")
        system.state = free
        model.refresh()
        XCTAssertEqual(store.shortcut(for: .captureArea), shiftCommand4, "taken while the instructions show")
        XCTAssertEqual(model.step, .systemKeys, "the user moves on when ready")
    }

    func testKeysTurnedOffLaterAreStillTaken() {
        model.choose(.replaceSystem)
        model.advance()
        model.advance()
        XCTAssertEqual(model.step, .desktopIcons)
        system.state = free
        model.refresh()
        XCTAssertEqual(store.shortcut(for: .captureArea), shiftCommand4)
    }

    func testKeysTurnedOffAfterAQuitAreTakenAtTheNextLaunch() {
        model.choose(.replaceSystem)
        model.finish()
        system.state = free
        let later = OnboardingModel(permission: permission,
                                    settings: AppSettings(defaults: UserDefaults(suiteName: suiteName)!),
                                    shortcuts: store, systemShortcuts: system)
        later.resumeWaitingForSystemKeys()
        XCTAssertEqual(store.shortcut(for: .captureArea), shiftCommand4)
        XCTAssertFalse(later.settings.wantsSystemShortcuts)
    }

    func testNothingIsReadAtLaunchWhenNoKeyWasAskedFor() {
        let before = system.reads
        model.resumeWaitingForSystemKeys()
        XCTAssertEqual(system.reads, before)
    }

    func testTheAllInOneKeyIsClaimedToo() {
        let shiftCommand5 = KeyboardShortcuts.Shortcut(.five, modifiers: [.command, .shift])
        model.choose(.replaceSystem)
        system.state = SystemShortcutState(fullscreenFree: true, areaFree: true, allInOneFree: false)
        model.refresh()
        XCTAssertFalse(model.areSystemKeysTaken)
        system.state.allInOneFree = true
        model.refresh()
        XCTAssertEqual(store.shortcut(for: .allInOne), shiftCommand5)
        XCTAssertNil(store.shortcut(for: .captureWindow))
        model.choose(.alongside)
        XCTAssertEqual(store.shortcut(for: .allInOne), initial(.allInOne), "given back")

        let held = SymbolicHotKey(keyCode: kVK_ANSI_5, modifiers: cmdKey | shiftKey, isEnabled: true)
        XCTAssertEqual(SymbolicHotKey.state(of: [held]), SystemShortcutState(fullscreenFree: true, areaFree: true, allInOneFree: false))
    }

    func testOnlyTheFreeKeyIsClaimed() {
        model.choose(.replaceSystem)
        system.state = SystemShortcutState(fullscreenFree: false, areaFree: true)
        model.refresh()
        XCTAssertEqual(store.shortcut(for: .captureArea), shiftCommand4)
        XCTAssertEqual(store.shortcut(for: .captureFullscreen), initial(.captureFullscreen), "never a key macOS still holds")
        XCTAssertTrue(settings.wantsSystemShortcuts, "still waiting for the other")
    }

    func testARecordedShortcutIsNeverReplaced() {
        let own = KeyboardShortcuts.Shortcut(.four, modifiers: [.control, .shift])
        store.setShortcut(own, for: .captureArea)               // recorded by the user
        model.choose(.replaceSystem)
        system.state = free
        model.refresh()
        XCTAssertEqual(store.shortcut(for: .captureArea), own, "left alone")
        XCTAssertEqual(store.shortcut(for: .captureFullscreen), shiftCommand3)
        XCTAssertTrue(model.areSystemKeysTaken, "nothing left to wait for")
        XCTAssertEqual(model.claimFreeSystemKeys(), [], "a second claim changes nothing")
    }

    func testNothingIsClaimedWhenAlongsideIsChosen() {
        model.choose(.alongside)
        system.state = free
        model.refresh()
        XCTAssertEqual(store.setCount, 0)
        XCTAssertFalse(settings.wantsSystemShortcuts)
        model.advance()
        XCTAssertEqual(model.step, .desktopIcons)
    }

    func testAlongsideGivesBackTheDefaultsTheAppMoved() {
        model.choose(.replaceSystem)
        system.state = free
        model.refresh()
        XCTAssertEqual(store.shortcut(for: .captureArea), shiftCommand4)

        // A later walk (a new process): the record of what the app moved is kept.
        let reloaded = AppSettings(defaults: UserDefaults(suiteName: suiteName)!)
        let later = OnboardingModel(permission: permission, settings: reloaded, shortcuts: store, systemShortcuts: system)
        later.start(at: .defaultTool)
        later.choose(.alongside)
        XCTAssertEqual(store.shortcut(for: .captureFullscreen), initial(.captureFullscreen))
        XCTAssertEqual(store.shortcut(for: .captureArea), initial(.captureArea))
        XCTAssertEqual(reloaded.claimedSystemShortcuts, [], "given back once")
    }

    func testAlongsideLeavesShortcutsTheUserSetAlone() {
        // The app claims ⇧⌘3; the user then records their own Capture Fullscreen key.
        model.choose(.replaceSystem)
        system.state = SystemShortcutState(fullscreenFree: true, areaFree: false)
        model.refresh()
        XCTAssertEqual(store.shortcut(for: .captureFullscreen), shiftCommand3)
        let own = KeyboardShortcuts.Shortcut(.three, modifiers: [.control, .option])
        store.setShortcut(own, for: .captureFullscreen)
        // The user put ⇧⌘4 on Capture Area by hand; the app never moved it.
        store.setShortcut(shiftCommand4, for: .captureArea)

        model.choose(.alongside)
        XCTAssertEqual(store.shortcut(for: .captureFullscreen), own)
        XCTAssertEqual(store.shortcut(for: .captureArea), shiftCommand4)
    }

    func testAlongsideWithNothingClaimedChangesNothing() {
        model.choose(.alongside)
        XCTAssertEqual(store.setCount, 0)
    }

    func testStateIsReadOnlyOnTheShortcutSteps() {
        model.start(at: .welcome)
        let before = system.reads
        model.refresh(); model.refresh()
        XCTAssertEqual(system.reads, before, "not read on Welcome")
        model.advance()                                          // the default tool question
        XCTAssertGreaterThan(system.reads, before)
    }

    func testCarbonReaderParsesAnEnabledAndADisabledEntry() {
        let code = kHISymbolicHotKeyCode as String
        let mods = kHISymbolicHotKeyModifiers as String
        let enabled = kHISymbolicHotKeyEnabled as String
        let entries: [[String: Any]] = [
            [code: NSNumber(value: kVK_ANSI_4), mods: NSNumber(value: cmdKey | shiftKey), enabled: kCFBooleanTrue!],
            [code: NSNumber(value: kVK_ANSI_3), mods: NSNumber(value: cmdKey | shiftKey), enabled: kCFBooleanFalse!],
            // The ⌃⇧⌘ clipboard variant may stay on.
            [code: NSNumber(value: kVK_ANSI_3), mods: NSNumber(value: cmdKey | shiftKey | controlKey), enabled: kCFBooleanTrue!],
            [mods: NSNumber(value: 0)],
        ]
        let parsed = SymbolicHotKey.parse(entries)
        XCTAssertEqual(parsed.count, 3)
        XCTAssertEqual(parsed[0], SymbolicHotKey(keyCode: kVK_ANSI_4, modifiers: 768, isEnabled: true))
        XCTAssertEqual(SymbolicHotKey.state(of: parsed), SystemShortcutState(fullscreenFree: true, areaFree: false))
        XCTAssertEqual(SymbolicHotKey.state(of: []), SystemShortcutState(fullscreenFree: true, areaFree: true))
    }
}
