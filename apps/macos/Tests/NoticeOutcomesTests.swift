import AppKit
import XCTest
@testable import Openshot

/// What the app says after something was asked of it: done, went wrong, or
/// not tried. Said only when nothing else on screen shows it.
@MainActor
final class NoticeOutcomesTests: XCTestCase {
    private var tmp: URL!
    private var suiteName: String!
    private var settings: AppSettings!
    private var pasteboard: NSPasteboard!
    private var env: AppEnvironment!
    private var beeps = 0

    override func setUp() async throws {
        tmp = try makeTempFolder("NoticeOutcomesTests")
        suiteName = "NoticeOutcomesTests.\(UUID().uuidString)"
        settings = AppSettings(defaults: UserDefaults(suiteName: suiteName)!)
        settings.saveFolder = tmp
        pasteboard = makeTestPasteboard()
        env = AppEnvironment(settings: settings, permission: FakePermission(), historyRoot: tmp.appendingPathComponent("History"),
                             captureRoot: tmp.appendingPathComponent("Captures"))
        env.pasteboard = pasteboard
        beeps = 0
        env.beep = { [unowned self] in beeps += 1 }
    }

    override func tearDown() async throws {
        env.quickAccess.closeAll()
        env.pins.closeAll()
        env = nil
        pasteboard.releaseGlobally()
        UserDefaults().removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: tmp)
    }

    private func capture() throws -> Capture {
        let file = tmp.appendingPathComponent("\(UUID().uuidString).png")
        try ImageFileWriter.writePNG(makeTestImage(width: 40, height: 30), scale: 1, to: file)
        return Capture(id: UUID(), fileURL: file, pixelSize: CGSize(width: 40, height: 30), scale: 1, kind: .area,
                       screenRect: nil, displayID: CGMainDisplayID(), createdAt: Date(), savedURL: nil)
    }

    private var title: String? { env.notices.panel?.title }

    // MARK: The helpers

    func testSuccessIsBriefAndFailureStaysToBeRead() {
        let done = Notice.success("Done"), failed = Notice.failure("Failed", "Why"), refused = Notice.refused("Not now")
        XCTAssertEqual([done.outcome, failed.outcome, refused.outcome], [.success, .failure, nil])
        XCTAssertEqual([done.role, failed.role, refused.role], [.done, .failure, .failure])
        XCTAssertEqual([done.seconds, failed.seconds, refused.seconds], [Notice.brief, Notice.long, Notice.brief])
        XCTAssertEqual(Notice.success("Done", action: .init(title: "Open", name: "Open") {}).seconds, Notice.actionable,
                       "time to reach the button")
        XCTAssertNotEqual(Notice.Outcome.success.tint, Notice.Outcome.failure.tint)
    }

    func testSavedNamesTheFileOrCountsThem() throws {
        let one = tmp.appendingPathComponent("a.png"), two = tmp.appendingPathComponent("b.png")
        XCTAssertNil(Notice.saved([]))
        let single = try XCTUnwrap(Notice.saved([one]))
        XCTAssertEqual([single.title, single.detail, single.action?.title], ["Saved", "a.png", "Show in Finder"])
        XCTAssertEqual(Notice.saved([one, two])?.title, "2 captures saved")
    }

    func testWhereACaptureWent() {
        let file = tmp.appendingPathComponent("a.png")
        XCTAssertNil(Notice.went(savedTo: nil, copied: nil))
        XCTAssertEqual(Notice.went(savedTo: file, copied: nil)?.title, "Saved")
        XCTAssertEqual(Notice.went(savedTo: nil, copied: true)?.title, "Copied")
        XCTAssertEqual(Notice.went(savedTo: file, copied: true)?.title, "Saved and copied")
        XCTAssertEqual(Notice.went(savedTo: file, copied: false)?.title, "Not copied")
    }

    // MARK: Copy

    func testCopyingFromACardAPinAndTheEditorIsTold() throws {
        let c = try capture()
        env.quickAccess.present(c)
        env.quickAccess.thumbnailCopy(c.id)
        XCTAssertEqual(title, "Copied")
        XCTAssertNotNil(pasteboard.data(forType: .png))
        env.notices.panel?.click()

        env.pin(c)
        env.pins.pinCopy(try XCTUnwrap(env.pins.panels.first))
        XCTAssertEqual(title, "Copied")
        env.notices.panel?.click()

        env.editorCopy(c)
        XCTAssertEqual(title, "Copied")
    }

    /// "Copied" is never said of a copy that did not happen, and the
    /// clipboard keeps what it had.
    func testACopyWithNoFileIsAFailure() throws {
        let c = try capture()
        try FileManager.default.removeItem(at: c.fileURL)
        pasteboard.clearContents()
        pasteboard.setString("before", forType: .string)
        for mode in ClipboardMode.allCases {
            settings.clipboardMode = mode
            XCTAssertFalse(env.actions.copy(c), "\(mode)")
        }
        env.editorCopy(c)
        XCTAssertEqual(title, "Not copied")
        XCTAssertEqual(pasteboard.string(forType: .string), "before")
    }

    // MARK: Save

    func testSavingFromACardIsToldWithTheFile() throws {
        let c = try capture()
        env.quickAccess.present(c)
        env.quickAccess.thumbnailSave(c.id)
        XCTAssertEqual(title, "Saved")
        let name = try XCTUnwrap(env.notices.panel?.preview)
        XCTAssertTrue(FileManager.default.fileExists(atPath: tmp.appendingPathComponent(name).path), name)
        XCTAssertNotNil(env.notices.panel?.openButton, "Show in Finder")
    }

    func testSavingEveryCardIsToldOnce() throws {
        for _ in 0..<3 { env.quickAccess.present(try capture()) }
        env.quickAccess.saveAll()
        XCTAssertEqual(title, "3 captures saved")
    }

    func testSavingFromTheEditorAndAPinIsTold() throws {
        let asked = FakeSavePanel()
        asked.url = tmp.appendingPathComponent("Pinned.png")
        env.savePanel = asked
        let c = try capture()
        XCTAssertNotNil(env.editorSave(c, askingWhere: false))
        XCTAssertEqual(title, "Saved")
        env.notices.panel?.click()
        env.pin(c)
        env.pins.pinSave(try XCTUnwrap(env.pins.panels.first))
        XCTAssertEqual(title, "Saved")
    }

    // MARK: What cannot be done

    func testARefusalSaysWhyAsWellAsBeeping() {
        env.pinLastScreenshot()
        XCTAssertEqual(title, "No recent screenshot"); XCTAssertEqual(beeps, 1)
        env.annotateFromClipboard()
        XCTAssertEqual(title, "No image on the clipboard"); XCTAssertEqual(beeps, 2)
    }

    // MARK: The system's keys

    func testKeysAreToldWhenTheyAreTakenHoweverLate() {
        let store = FakeShortcutStore(), system = FakeSystemShortcuts()
        let model = OnboardingModel(permission: FakePermission(), settings: settings, shortcuts: store, systemShortcuts: system)
        defer { model.stopPolling(); settings.wantsSystemShortcuts = false }
        var told: [[SystemScreenshotKey]] = []
        model.onKeysTaken = { told.append($0) }
        XCTAssertFalse(model.takeSystemKeys())
        XCTAssertEqual(told, [], "macOS holds them all")
        system.state = SystemShortcutState(fullscreenFree: false, areaFree: false, allInOneFree: true)
        model.refresh()
        XCTAssertEqual(told, [[.allInOne]])
        system.state = SystemShortcutState(fullscreenFree: true, areaFree: true, allInOneFree: true)
        model.refresh()
        XCTAssertEqual(told, [[.allInOne], [.fullscreen, .area]], "each once")
        XCTAssertEqual(AppEnvironment.notice(forTaken: [.allInOne]).detail, "Openshot now uses ⇧⌘5.")
    }
}

/// After a capture: a word about where it went, unless something shows it.
@MainActor
final class UnseenCaptureTests: XCTestCase {
    private var tmp: URL!
    private var suiteName: String!
    private var settings: AppSettings!
    private var pasteboard: NSPasteboard!
    private var told: [String?] = []
    private var coordinator: CaptureCoordinator!
    private var presenter: FakePresenter!

    override func setUp() async throws {
        tmp = try makeTempFolder("UnseenCaptureTests")
        suiteName = "UnseenCaptureTests.\(UUID().uuidString)"
        settings = AppSettings(defaults: UserDefaults(suiteName: suiteName)!)
        settings.saveFolder = tmp
        settings.playSounds = false
        told = []
        presenter = FakePresenter()
        let permission = FakePermission()
        permission.isGranted = true
        pasteboard = makeTestPasteboard()
        let actions = CaptureActions(settings: settings, pasteboard: pasteboard, savePanel: FakeSavePanel())
        coordinator = CaptureCoordinator(
            capturer: FakeCapturer(), permission: permission, permissionUI: FakePermissionUI(), selection: FakeSelection(),
            presenter: presenter, errors: FakeErrors(), store: CaptureStore(root: tmp.appendingPathComponent("Captures")),
            settings: settings, actions: actions, currentDisplay: { (1, CGRect(x: 0, y: 0, width: 1440, height: 900)) })
        coordinator.onUnseen = { [unowned self] in told.append(Notice.went(savedTo: $0, copied: $1)?.title) }
    }

    override func tearDown() async throws {
        pasteboard.releaseGlobally()
        UserDefaults().removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: tmp)
    }

    func testOneThatIsOnlyCopiedOrSavedIsTold() async {
        await coordinator.start(.fullscreen, disposition: .only(.copy))
        XCTAssertEqual(told, ["Copied"])
        await coordinator.start(.fullscreen, disposition: .only(.save))
        XCTAssertEqual(told, ["Copied", "Saved"])
        settings.showOverlayAfterCapture = false
        settings.copyAfterCapture = true
        settings.saveAfterCapture = true
        await coordinator.start(.fullscreen)
        XCTAssertEqual(told, ["Copied", "Saved", "Saved and copied"])
    }

    func testOneWithACardOrAPinIsNot() async {
        settings.copyAfterCapture = true
        settings.saveAfterCapture = true
        settings.showOverlayAfterCapture = true
        await coordinator.start(.fullscreen)
        await coordinator.start(.fullscreen, disposition: .only(.pin))
        XCTAssertEqual([presenter.presented.count, presenter.pinned.count], [1, 1])
        XCTAssertEqual(told, [])
    }
}
