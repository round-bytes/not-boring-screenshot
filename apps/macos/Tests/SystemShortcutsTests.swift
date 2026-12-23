import Carbon
import KeyboardShortcuts
import XCTest
@testable import NotBoringScreenshot

/// The shortcuts step: the app takes ⇧⌘3 and ⇧⌘4 only once macOS has let
/// go of them, and never over a shortcut the user recorded.
@MainActor
final class SystemShortcutsTests: XCTestCase {
    private var suiteName: String!
    private var settings: AppSettings!
    private var permission: FakePermission!
    private var store: FakeShortcutStore!
    private var system: FakeSystemShortcuts!
    private var clock: FakeClock!
    private var model: OnboardingModel!

    override func setUp() async throws {
        suiteName = "SystemShortcutsTests.\(UUID().uuidString)"
        settings = AppSettings(defaults: UserDefaults(suiteName: suiteName)!)
        permission = FakePermission()
        permission.isGranted = true
        store = FakeShortcutStore()
        system = FakeSystemShortcuts()
        clock = FakeClock()
        let clock = self.clock!
        model = OnboardingModel(permission: permission, settings: settings, shortcuts: store, systemShortcuts: system,
                                now: { clock.now })
        model.start(at: .shortcuts)
    }

    override func tearDown() async throws {
        UserDefaults().removePersistentDomain(forName: suiteName)
    }

    private let shiftCommand3 = KeyboardShortcuts.Shortcut(.three, modifiers: [.command, .shift])
    private let shiftCommand4 = KeyboardShortcuts.Shortcut(.four, modifiers: [.command, .shift])

    func testBothKeysFreeAreClaimed() {
        model.choose(.replaceSystem)
        XCTAssertFalse(model.canContinue, "macOS still holds both")
        XCTAssertEqual(model.status(of: .area), .heldBySystem)
        system.state = SystemShortcutState(fullscreenFree: true, areaFree: true)
        model.refresh()
        XCTAssertEqual(store.shortcut(for: .captureFullscreen), shiftCommand3)
        XCTAssertEqual(store.shortcut(for: .captureArea), shiftCommand4)
        XCTAssertEqual(model.status(of: .area), .yours)
        XCTAssertTrue(model.canContinue)
    }

    func testTheAllInOneKeyIsClaimedToo() {
        let shiftCommand5 = KeyboardShortcuts.Shortcut(.five, modifiers: [.command, .shift])
        model.choose(.replaceSystem)
        system.state = SystemShortcutState(fullscreenFree: true, areaFree: true, allInOneFree: false)
        model.refresh()
        XCTAssertEqual(model.status(of: .allInOne), .heldBySystem)
        XCTAssertFalse(model.canContinue); XCTAssertTrue(model.showsContinueAnyway)
        system.state.allInOneFree = true
        model.refresh()
        XCTAssertEqual(store.shortcut(for: .allInOne), shiftCommand5)
        XCTAssertNil(store.shortcut(for: .captureWindow))
        XCTAssertTrue(model.canContinue)
        model.choose(.alongside)
        XCTAssertEqual(store.shortcut(for: .allInOne), KeyboardShortcuts.Name.allInOne.initialShortcut, "given back")

        let held = SymbolicHotKey(keyCode: kVK_ANSI_5, modifiers: cmdKey | shiftKey, isEnabled: true)
        XCTAssertEqual(SymbolicHotKey.state(of: [held]), SystemShortcutState(fullscreenFree: true, areaFree: true, allInOneFree: false))
    }

    func testOnlyTheFreeKeyIsClaimed() {
        model.choose(.replaceSystem)
        system.state = SystemShortcutState(fullscreenFree: false, areaFree: true)
        model.refresh()
        XCTAssertEqual(store.shortcut(for: .captureArea), shiftCommand4)
        XCTAssertEqual(store.shortcut(for: .captureFullscreen), KeyboardShortcuts.Name.captureFullscreen.initialShortcut,
                       "never a key macOS still holds")
        XCTAssertEqual(model.status(of: .fullscreen), .heldBySystem)
        XCTAssertFalse(model.canContinue)
        XCTAssertTrue(model.showsContinueAnyway, "one key claimed: Continue anyway is offered")

        // The user turns ⇧⌘4 back on in System Settings: it is reported as
        // held again and never shown as the app's.
        system.state = SystemShortcutState(fullscreenFree: false, areaFree: false)
        model.refresh()
        XCTAssertEqual(model.status(of: .area), .heldBySystem)
    }

    func testAKeyTakenBackIsNotClaimedAgainOverTheUser() {
        let own = KeyboardShortcuts.Shortcut(.four, modifiers: [.control, .shift])
        store.setShortcut(own, for: .captureArea)               // recorded by the user
        model.choose(.replaceSystem)
        system.state = SystemShortcutState(fullscreenFree: true, areaFree: true)
        model.refresh()
        XCTAssertEqual(store.shortcut(for: .captureArea), own, "left alone")
        XCTAssertEqual(store.shortcut(for: .captureFullscreen), shiftCommand3)
        if case .keptCustom = model.status(of: .area) {} else { XCTFail("the status says the user's shortcut is kept") }
        XCTAssertTrue(model.canContinue, "nothing left to wait for")
        XCTAssertEqual(model.claimFreeSystemKeys(), [], "a second claim changes nothing")
    }

    func testNothingIsClaimedWhenAlongsideIsChosen() {
        model.choose(.alongside)
        system.state = SystemShortcutState(fullscreenFree: true, areaFree: true)
        model.refresh()
        XCTAssertEqual(store.setCount, 0)
        XCTAssertTrue(model.canContinue)
    }

    func testAlongsideGivesBackTheDefaultsTheAppMoved() {
        model.choose(.replaceSystem)
        system.state = SystemShortcutState(fullscreenFree: true, areaFree: true)
        model.refresh()
        XCTAssertEqual(store.shortcut(for: .captureArea), shiftCommand4)

        // A later walk (a new process): the record of what the app moved is kept.
        let reloaded = AppSettings(defaults: UserDefaults(suiteName: suiteName)!)
        let later = OnboardingModel(permission: permission, settings: reloaded, shortcuts: store, systemShortcuts: system)
        later.start(at: .shortcuts, freelyNavigable: true)
        later.choose(.alongside)
        XCTAssertEqual(store.shortcut(for: .captureFullscreen), KeyboardShortcuts.Name.captureFullscreen.initialShortcut)
        XCTAssertEqual(store.shortcut(for: .captureArea), KeyboardShortcuts.Name.captureArea.initialShortcut)
        XCTAssertEqual(reloaded.claimedSystemShortcuts, [], "given back once")
        XCTAssertEqual(later.status(of: .area), .free, "the key is free again for macOS's own use or a new claim")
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

    func testNoChoiceBlocksContinueOnAFirstRun() {
        XCTAssertNil(model.shortcutChoice)
        XCTAssertFalse(model.canContinue)
    }

    func testContinueAnywayAppearsAfterThirtySeconds() {
        model.choose(.replaceSystem)
        XCTAssertFalse(model.showsContinueAnyway)
        clock.now += 29
        XCTAssertFalse(model.showsContinueAnyway)
        clock.now += 2
        XCTAssertTrue(model.showsContinueAnyway)
        model.forceAdvance()
        XCTAssertEqual(model.step, .tryIt)
    }

    func testStateIsPolledOnlyOnTheShortcutsStep() {
        model.start(at: .welcome)
        let before = system.reads
        model.refresh(); model.refresh()
        XCTAssertEqual(system.reads, before, "not read on Welcome")
        model.advance()                                          // permission (granted at launch)
        model.refresh()
        XCTAssertEqual(system.reads, before)
        model.advance()                                          // shortcuts
        model.refresh()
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
