import AppKit
import XCTest
@testable import NotBoringScreenshot

/// Esc dismisses every transient surface the app shows. (The selection
/// overlay's Esc is covered by SelectionCancelKeyTests; the editor's Esc
/// clears the selection or cancels a crop, covered by CanvasViewTests.)
@MainActor
final class EscapeTests: XCTestCase {
    private var tmp: URL!
    private var suiteName: String!
    private var settings: AppSettings!
    private var env: AppEnvironment!

    override func setUp() async throws {
        tmp = try makeTempFolder("EscapeTests")
        suiteName = "EscapeTests.\(UUID().uuidString)"
        settings = AppSettings(defaults: UserDefaults(suiteName: suiteName)!)
        let permission = FakePermission()
        permission.isGranted = true
        env = AppEnvironment(settings: settings, permission: permission)
    }

    override func tearDown() async throws {
        env.closeAllOverlays()
        env.closeAllPinned()
        env = nil
        UserDefaults().removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: tmp)
    }

    private func capture() throws -> Capture {
        let file = tmp.appendingPathComponent("\(UUID().uuidString).png")
        try ImageFileWriter.writePNG(makeTestImage(width: 40, height: 30), scale: 1, to: file)
        return Capture(id: UUID(), fileURL: file, pixelSize: CGSize(width: 40, height: 30), scale: 1, kind: .area,
                       screenRect: nil, displayID: CGMainDisplayID(), createdAt: Date(), savedURL: nil)
    }

    func testEscOnAThumbnailClosesItAndRestoreBringsItBack() throws {
        let c = try capture()
        env.present(c)
        XCTAssertTrue(env.quickAccess.isShowing(id: c.id))
        env.quickAccess.thumbnailEscape(c.id)
        XCTAssertFalse(env.quickAccess.isShowing(id: c.id))
        env.restoreRecentlyClosed()
        XCTAssertTrue(env.quickAccess.isShowing(id: c.id), "Esc closes like the close button, not like Delete")
    }

    func testEscOnAPinClosesIt() throws {
        env.pin(try capture())
        let panel = try XCTUnwrap(env.pins.panels.first)
        panel.cancelOperation(nil)
        XCTAssertTrue(env.pins.panels.isEmpty)
    }

    func testPinningLeavesTheCardInPlace() throws {
        let c = try capture()
        env.present(c)
        env.pin(c)
        XCTAssertEqual(env.pins.panels.count, 1)
        XCTAssertTrue(env.quickAccess.isShowing(id: c.id), "the card stays while its capture is pinned")
    }

    func testEscOnAPinLeavesEveryCardAlone() throws {
        let c = try capture(), other = try capture()
        env.present(other)
        env.present(c)
        env.pin(c)
        let panel = try XCTUnwrap(env.pins.panels.first)
        panel.cancelOperation(nil)
        XCTAssertTrue(env.pins.panels.isEmpty, "Esc closed the pin")
        XCTAssertTrue(env.quickAccess.isShowing(id: c.id), "its own card is still at the bottom left")
        XCTAssertTrue(env.quickAccess.isShowing(id: other.id), "and so is every other card")
    }

    func testACardThatWasNotClickedIgnoresEsc() throws {
        // A pin with the keyboard closes; if key status lands on a card, a
        // second Esc must not close that card.
        let c = try capture()
        env.present(c)
        let panel = try XCTUnwrap(env.quickAccess.panels[c.id])
        XCTAssertFalse(panel.hasKeyboardFromClick)
        panel.thumbnail.cancelOperation(nil)
        panel.thumbnail.keyDown(with: try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
            characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)))
        XCTAssertTrue(env.quickAccess.isShowing(id: c.id), "no click, no close")

        panel.takeKeyboard()                           // a click on the card
        XCTAssertTrue(panel.hasKeyboardFromClick)
        panel.resignKey()                              // the keyboard went elsewhere
        panel.thumbnail.cancelOperation(nil)
        XCTAssertTrue(env.quickAccess.isShowing(id: c.id), "the click no longer counts")

        panel.takeKeyboard()
        panel.thumbnail.cancelOperation(nil)
        XCTAssertFalse(env.quickAccess.isShowing(id: c.id), "Esc after a click closes it, as before")
    }

    func testAPinMadeFromAClickedCardTakesTheKeyboardSoEscClosesThePin() throws {
        let c = try capture()
        env.present(c)
        var keyboard: PinPanel?
        env.pins.cardHoldsKeyboard = { true }         // the card was clicked and has the keyboard
        env.pins.giveKeyboard = { keyboard = $0 }
        env.pin(c)
        let panel = try XCTUnwrap(env.pins.panels.first)
        XCTAssertTrue(keyboard === panel, "otherwise Esc would go to the card and close it instead")
    }

    func testEscClosesTheWelcomeGuideAndKeepsItsStep() throws {
        let model = OnboardingModel(permission: FakePermission(), settings: settings, shortcuts: FakeShortcutStore(),
                                    systemShortcuts: FakeSystemShortcuts())
        var closed = 0
        let controller = OnboardingWindowController(model: model, onOpen: {}, onClose: { closed += 1 },
                                                    relaunch: {}, openKeyboardSettings: {})
        model.start(at: .defaultTool)
        let window = try XCTUnwrap(controller.window)
        window.cancelOperation(nil)
        XCTAssertEqual(closed, 1, "the window closed")
        XCTAssertFalse(model.isActive)
        XCTAssertEqual(settings.onboardingStep, .defaultTool, "progress is kept, as with the close button")
        XCTAssertFalse(settings.hasCompletedOnboarding)
    }
}
