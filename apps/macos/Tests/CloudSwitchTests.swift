import AppKit
import XCTest
@testable import NotBoringScreenshot

/// Upload controls exist only while an upload backend does: one switch,
/// `AppEnvironment.isCloudAvailable`, decides for every entry point.
@MainActor
final class CloudSwitchTests: XCTestCase {
    private var tmp: URL!
    private var suiteName: String!
    private var settings: AppSettings!
    private var pasteboard: NSPasteboard!
    /// Every fake a test made, and every app: a test that fails while a gate
    /// is closed leaves no upload waiting.
    private var destinations: [FakeDestination] = []
    private var environments: [AppEnvironment] = []

    override func setUp() async throws {
        destinations = []
        environments = []
        tmp = try makeTempFolder("CloudSwitchTests")
        suiteName = "CloudSwitchTests.\(UUID().uuidString)"
        settings = AppSettings(defaults: UserDefaults(suiteName: suiteName)!)
        pasteboard = makeTestPasteboard()
    }

    override func tearDown() async throws {
        for destination in destinations {
            destination.readiness.open()
            destination.finish.open()
        }
        for env in environments { await env.uploads?.settled() }
        environments = []
        destinations = []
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

    func testTheSwitchIsOffByDefault() {
        XCTAssertFalse(AppEnvironment(settings: settings, permission: FakePermission()).isCloudAvailable)
        XCTAssertTrue(AppEnvironment(settings: settings, permission: FakePermission(), isCloudAvailable: true).isCloudAvailable)
    }

    // MARK: Thumbnail

    private func thumbnail(showsUpload: Bool) -> ThumbnailView {
        let view = ThumbnailView(captureID: UUID(), image: nil, size: CGSize(width: 220, height: 140), showsUpload: showsUpload)
        view.layoutSubtreeIfNeeded()
        return view
    }

    private func commandU() throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.command], timestamp: 0,
                                       windowNumber: 0, context: nil, characters: "u", charactersIgnoringModifiers: "u",
                                       isARepeat: false, keyCode: 32))
    }

    func testThumbnailWithoutCloudHasNoUploadButtonAndIgnoresCommandU() throws {
        let view = thumbnail(showsUpload: false)
        view.showHoverForSnapshot(true)
        let delegate = RecordingThumbnailDelegate()
        view.delegate = delegate
        // Upload sat in the bottom-right corner; the other three remain.
        XCTAssertFalse(view.hitTest(CGPoint(x: 198, y: 22)) is NSButton, "no upload button")
        for point in [CGPoint(x: 22, y: 22), CGPoint(x: 22, y: 118), CGPoint(x: 198, y: 118)] {
            XCTAssertTrue(view.hitTest(point) is NSButton, "no button at \(point)")
        }
        XCTAssertFalse(view.performKeyEquivalent(with: try commandU()))
        XCTAssertEqual(delegate.calls, [])
    }

    func testThumbnailWithCloudHasTheUploadButtonAndCommandU() throws {
        let view = thumbnail(showsUpload: true)
        view.showHoverForSnapshot(true)
        let delegate = RecordingThumbnailDelegate()
        view.delegate = delegate
        let button = try XCTUnwrap(view.hitTest(CGPoint(x: 198, y: 22)) as? NSButton)
        XCTAssertEqual(button.toolTip, "Upload (⌘U)")
        XCTAssertTrue(view.performKeyEquivalent(with: try commandU()))
        XCTAssertEqual(delegate.calls, ["upload"])
    }

    private func quickAccess(_ hooks: FakeHooks) -> QuickAccessController {
        let actions = CaptureActions(settings: settings, pasteboard: pasteboard, savePanel: FakeSavePanel())
        return QuickAccessController(settings: settings, actions: actions, hooks: hooks)
    }

    func testThumbnailMenuAndViewFollowTheSwitch() throws {
        let c = try capture()
        for available in [false, true] {
            let hooks = FakeHooks(isCloudAvailable: available)
            let controller = quickAccess(hooks)
            let titles = controller.thumbnailMenu(c.id).items.map(\.title)
            XCTAssertEqual(titles.contains("Upload"), available, "menu: \(titles)")
            XCTAssertTrue(titles.contains("Annotate"))
            XCTAssertEqual(controller.makeThumbnail(for: c, size: CGSize(width: 220, height: 140)).showsUpload, available)
            controller.present(c)
            controller.thumbnailUpload(c.id)
            XCTAssertEqual(hooks.uploads, available ? 1 : 0)
            controller.closeAll()
        }
    }

    // MARK: Editor

    func testEditorBottomBarAndMenuValidationFollowTheSwitch() throws {
        let c = try capture()
        for available in [false, true] {
            let host = FakeEditorHost(isCloudAvailable: available)
            let editor = try EditorWindowController(capture: c, registry: EditorRegistry(), host: host)
            let titles = editor.actionButtons.map(\.name)
            XCTAssertEqual(titles, available ? ["Share", "Pin", "Copy", "Upload"] : ["Share", "Pin", "Copy"])
            let item = NSMenuItem(title: "Upload", action: #selector(EditorMenuActions.uploadCapture(_:)), keyEquivalent: "u")
            XCTAssertEqual(editor.validateMenuItem(item), available)
            editor.close()
        }
    }

    // MARK: Menus

    func testMainMenuHasUploadOnlyWithCloud() {
        for available in [false, true] {
            let menu = MainMenu.build(actions: FakeActions(isCloudAvailable: available))
            let file = menu.items.first { $0.title == "File" }?.submenu
            let titles = file?.items.map(\.title) ?? []
            XCTAssertEqual(titles.contains("Upload"), available, "File menu: \(titles)")
        }
    }

    func testStatusMenuHasNoUploadItem() {
        let menu = StatusMenuLayout.buildMenu(actions: FakeActions(isCloudAvailable: false))
        XCTAssertFalse(menu.items.contains { $0.title.localizedCaseInsensitiveContains("upload") })
    }

    // MARK: Uploads

    /// The app with uploads to fakes: nothing here reaches the Keychain or
    /// the network.
    private func environment(_ drive: FakeDestination, cloud: FakeDestination? = nil, available: Bool = true) -> AppEnvironment {
        let cloud = cloud ?? FakeDestination(.notBoringCloud)
        destinations += [drive, cloud]
        let env = AppEnvironment(settings: settings, permission: FakePermission(), isCloudAvailable: available,
                                 uploadDestinations: UploadDestinations(googleDrive: drive, notBoringCloud: cloud),
                                 historyRoot: tmp.appendingPathComponent("History"), captureRoot: tmp.appendingPathComponent("Captures"))
        env.pasteboard = pasteboard
        environments.append(env)
        return env
    }

    private func untilHeld(_ destination: FakeDestination) async {
        let held = expectation(description: "the upload is held")
        destination.onUploadHeld = { held.fulfill() }
        await fulfillment(of: [held], timeout: 5)
        destination.onUploadHeld = nil
    }

    func testTheSwitchWithoutDestinationsUploadsNothing() throws {
        let env = AppEnvironment(settings: settings, permission: FakePermission(), isCloudAvailable: true,
                                 historyRoot: tmp.appendingPathComponent("History"), captureRoot: tmp.appendingPathComponent("Captures"))
        XCTAssertNil(env.uploads)
        env.upload(try capture())
        env.cancelUpload(UUID())
    }

    func testDestinationsWithTheSwitchOffUploadNothing() async throws {
        let drive = FakeDestination()
        let env = environment(drive, available: false)
        env.upload(try capture())
        await env.uploads?.settled()
        XCTAssertEqual([drive.readinessCount, drive.uploadCount], [0, 0])
    }

    func testAnUploadFromTheCardShowsOnTheCardAndCopiesTheLink() async throws {
        let drive = FakeDestination()
        drive.finish.close()
        drive.progressSteps = [0.5]
        let env = environment(drive)
        defer { env.quickAccess.closeAll() }
        let c = try capture()
        env.quickAccess.present(c)
        let card = try XCTUnwrap(env.quickAccess.panels[c.id]?.thumbnail)
        env.quickAccess.thumbnailUpload(c.id)
        await untilHeld(drive)
        XCTAssertEqual(card.statusText, "Uploading…")
        XCTAssertEqual(card.uploadProgress ?? 0, 0.5, accuracy: 0.0001)
        // The pointer is on the card, yet none of its buttons takes a click.
        card.showHoverForSnapshot(true)
        for button in card.hoverButtons {
            let centre = button.convert(CGPoint(x: button.bounds.midX, y: button.bounds.midY), to: card)
            XCTAssertFalse(card.hitTest(centre) is CardButton, "\(button.toolTip ?? "") takes a click while uploading")
        }
        drive.finish.open()
        await env.uploads?.settled()
        XCTAssertEqual(card.statusText, "Link copied")
        XCTAssertEqual(pasteboard.string(forType: .string), "https://example.com/s/one")
        XCTAssertEqual(drive.lastFile?.url, c.fileURL)
    }

    func testTheChosenDestinationGetsTheUpload() async throws {
        let drive = FakeDestination(), cloud = FakeDestination(.notBoringCloud)
        let env = environment(drive, cloud: cloud)
        settings.uploadDestination = .notBoringCloud
        env.upload(try capture())
        await env.uploads?.settled()
        XCTAssertEqual([drive.uploadCount, cloud.uploadCount], [0, 1])
    }

    func testTheEditorUploadsThroughTheSameCoordinator() async throws {
        let drive = FakeDestination()
        let env = environment(drive)
        env.editorUpload(try capture())
        await env.uploads?.settled()
        XCTAssertEqual(drive.uploadCount, 1)
        XCTAssertEqual(pasteboard.string(forType: .string), "https://example.com/s/one")
    }

    func testNotReadyOpensSettingsOnTheCloudTab() async throws {
        let drive = FakeDestination()
        drive.ready = false
        let env = environment(drive)
        defer {
            env.quickAccess.closeAll()
            env.settingsWindow.close()
        }
        let c = try capture()
        env.quickAccess.present(c)
        env.quickAccess.thumbnailUpload(c.id)
        await env.uploads?.settled()
        XCTAssertEqual(env.quickAccess.panels[c.id]?.thumbnail.statusText, "Connect a cloud in Settings")
        XCTAssertTrue(env.settingsWindow.isOpen)
        XCTAssertEqual(env.settingsWindow.selectedTabIdentifier, SettingsTab.cloud.rawValue)
    }

    func testShowCloudSettingsOpensTheCloudTab() {
        let env = environment(FakeDestination())
        defer { env.settingsWindow.close() }
        env.showCloudSettings()
        XCTAssertTrue(env.settingsWindow.isOpen)
        XCTAssertEqual(env.settingsWindow.selectedTabIdentifier, "cloud")
    }

    func testTheCardsCancelStopsTheUploadAndTheCardMayCloseAgain() async throws {
        let drive = FakeDestination()
        drive.finish.close()
        settings.autoCloseEnabled = true
        settings.autoCloseAction = .close
        let env = environment(drive)
        defer { env.quickAccess.closeAll() }
        let scheduler = FakeScheduler()
        env.quickAccess.schedule = { scheduler.schedule($0, $1) }
        let c = try capture()
        env.quickAccess.present(c)
        let card = try XCTUnwrap(env.quickAccess.panels[c.id]?.thumbnail)
        env.quickAccess.thumbnailUpload(c.id)
        await untilHeld(drive)
        scheduler.fireAll()
        XCTAssertTrue(env.quickAccess.isShowing(id: c.id), "a card stays while it uploads")
        XCTAssertEqual(scheduler.live, [])

        let cancel = try XCTUnwrap(card.allButtons.first { $0.toolTip == "Cancel Upload" })
        cancel.performClick(nil)
        XCTAssertNil(card.statusText, "idle at once")
        XCTAssertTrue(drive.sawCancel.isSet)
        XCTAssertFalse(try XCTUnwrap(env.uploads).isUploading(c.id))
        XCTAssertEqual(scheduler.live.count, 1, "its time begins again")
        drive.finish.open()
        await env.uploads?.settled()
        XCTAssertNil(card.statusText, "what the cancelled call returned is ignored")
        scheduler.fireAll()
        XCTAssertFalse(env.quickAccess.isShowing(id: c.id))
    }

    /// The press shows the upload at once, while the destination is still
    /// asked whether it is ready, and the card is not closed by its time
    /// meanwhile.
    func testTheCardShowsTheUploadFromThePressAndStaysWhileReadinessIsAsked() async throws {
        let drive = FakeDestination()
        drive.readiness.close()
        settings.autoCloseEnabled = true
        settings.autoCloseAction = .close
        let env = environment(drive)
        defer { env.quickAccess.closeAll() }
        let scheduler = FakeScheduler()
        env.quickAccess.schedule = { scheduler.schedule($0, $1) }
        let c = try capture()
        env.quickAccess.present(c)
        let card = try XCTUnwrap(env.quickAccess.panels[c.id]?.thumbnail)
        env.quickAccess.thumbnailUpload(c.id)
        XCTAssertEqual(card.statusText, "Uploading…")
        XCTAssertEqual(card.uploadProgress, 0, "an empty bar")
        XCTAssertEqual(card.allButtons.compactMap(\.toolTip), ["Cancel Upload"])
        scheduler.fireAll()
        XCTAssertTrue(env.quickAccess.isShowing(id: c.id), "a card stays while readiness is asked")
        drive.readiness.open()
        await env.uploads?.settled()
        XCTAssertEqual(card.statusText, "Link copied")
    }

    /// Whatever the card shows, it is not closed by its time while its
    /// capture uploads.
    func testACardIsNotClosedByItsTimeWhileItsCaptureUploads() throws {
        settings.autoCloseEnabled = true
        settings.autoCloseAction = .close
        let controller = quickAccess(FakeHooks(isCloudAvailable: true))
        defer { controller.closeAll() }
        let scheduler = FakeScheduler()
        controller.schedule = { scheduler.schedule($0, $1) }
        var uploading = true
        controller.isUploading = { _ in uploading }
        let c = try capture()
        controller.present(c)
        scheduler.fireAll()
        XCTAssertTrue(controller.isShowing(id: c.id))
        uploading = false
        controller.setStatus(.uploading(0), for: c.id)
        controller.setStatus(.idle, for: c.id)
        scheduler.fireAll()
        XCTAssertFalse(controller.isShowing(id: c.id), "closed once it is no longer uploading")
    }

    func testDeletingACardStopsItsUpload() async throws {
        let drive = FakeDestination()
        drive.finish.close()
        let env = environment(drive)
        defer { env.quickAccess.closeAll() }
        let c = try capture()
        env.quickAccess.present(c)
        env.quickAccess.thumbnailUpload(c.id)
        await untilHeld(drive)
        let delete = try XCTUnwrap(env.quickAccess.thumbnailMenu(c.id).items.first { $0.title == "Delete" })
        _ = (delete.target as AnyObject?)?.perform(delete.action, with: delete)
        XCTAssertFalse(env.quickAccess.contains(id: c.id))
        XCTAssertFalse(try XCTUnwrap(env.uploads).isUploading(c.id))
        XCTAssertTrue(drive.sawCancel.isSet)
        drive.finish.open()
        await env.uploads?.settled()
        XCTAssertNil(pasteboard.string(forType: .string), "no link for a capture that is gone")
    }

    func testAGifBeingMadeIsNotUploadedFromItsCard() throws {
        let hooks = FakeHooks(isCloudAvailable: true)
        let controller = quickAccess(hooks)
        defer { controller.closeAll() }
        let c = try capture()
        controller.present(c)
        controller.setStatus(.making(0.2), for: c.id)
        controller.thumbnailUpload(c.id)
        XCTAssertEqual(hooks.uploads, 0)
        XCTAssertTrue(controller.isMaking(c.id))
    }

    /// While its capture uploads, the card's menu offers to stop the upload
    /// in place of starting one, and stops it.
    func testTheCardsMenuCancelsTheUploadInProgress() throws {
        let hooks = FakeHooks(isCloudAvailable: true)
        let controller = quickAccess(hooks)
        defer { controller.closeAll() }
        var cancelled: [UUID] = []
        controller.onCancelUpload = { cancelled.append($0) }
        var uploading = false
        controller.isUploading = { _ in uploading }
        let c = try capture()
        controller.present(c)
        func titles() -> [String] { controller.thumbnailMenu(c.id).items.map(\.title) }
        XCTAssertTrue(titles().contains("Upload"))
        XCTAssertFalse(titles().contains("Cancel Upload"))

        uploading = true
        XCTAssertFalse(titles().contains("Upload"), "\(titles())")
        let cancel = try XCTUnwrap(controller.thumbnailMenu(c.id).items.first { $0.title == "Cancel Upload" }, "\(titles())")
        _ = (cancel.target as AnyObject?)?.perform(cancel.action, with: cancel)
        XCTAssertEqual(cancelled, [c.id])

        // From the press, the card shows the upload before it is under way.
        uploading = false
        controller.setStatus(.uploading(0), for: c.id)
        XCTAssertTrue(titles().contains("Cancel Upload"), "\(titles())")
        controller.setStatus(.done(link: "https://example.com/s/one", isPublic: true), for: c.id)
        XCTAssertTrue(titles().contains("Upload"), "once it is over, another can start")
    }

    // MARK: Quitting

    /// Quitting while an upload runs asks first. Cancel keeps the app and
    /// the upload; Quit stops the upload and quits.
    func testQuittingWhileUploadingAsksFirst() async throws {
        let drive = FakeDestination()
        drive.finish.close()
        let env = environment(drive)
        var asked: [Int] = []
        var answer = false
        env.confirmQuitWhileUploading = { count in
            asked.append(count)
            return answer
        }
        XCTAssertEqual(env.shouldTerminate(reply: { XCTFail("nothing to wait for") }), .terminateNow)
        XCTAssertEqual(asked, [], "nothing uploading, nothing asked")

        let c = try capture()
        env.upload(c)
        await untilHeld(drive)
        let uploads = try XCTUnwrap(env.uploads)
        XCTAssertTrue(uploads.isUploadingAny)
        XCTAssertEqual(env.shouldTerminate(reply: { XCTFail("not quitting") }), .terminateCancel)
        XCTAssertEqual(asked, [1])
        XCTAssertTrue(uploads.isUploading(c.id), "Cancel keeps the upload")
        XCTAssertFalse(drive.sawCancel.isSet)

        answer = true
        XCTAssertEqual(env.shouldTerminate(reply: { XCTFail("nothing to wait for") }), .terminateNow)
        XCTAssertEqual(asked, [1, 1])
        XCTAssertFalse(uploads.isUploadingAny, "Quit stops the upload")
        XCTAssertTrue(drive.sawCancel.isSet)
        drive.finish.open()
        await uploads.settled()
        XCTAssertNil(pasteboard.string(forType: .string), "no link from an upload stopped at quit")
    }

    /// The question says what is running, and offers Quit and Cancel.
    func testTheQuitQuestionSaysWhatIsRunning() {
        let one = AppEnvironment.quitWhileUploadingAlert(count: 1)
        XCTAssertEqual(one.messageText, "An upload is still running")
        XCTAssertEqual(one.informativeText, "Quitting stops it, and no link is copied.")
        XCTAssertEqual(one.buttons.map(\.title), ["Quit", "Cancel"])
        let three = AppEnvironment.quitWhileUploadingAlert(count: 3)
        XCTAssertEqual(three.messageText, "3 uploads are still running")
        XCTAssertEqual(three.informativeText, "Quitting stops them, and no links are copied.")
    }

    func testTheCardsCancelIsHandedOn() throws {
        let controller = quickAccess(FakeHooks(isCloudAvailable: true))
        var cancelled: [UUID] = []
        controller.onCancelUpload = { cancelled.append($0) }
        let id = UUID()
        controller.thumbnailCancelUpload(id)
        XCTAssertEqual(cancelled, [id])
    }
}

@MainActor
final class FakeHooks: CaptureHooks {
    let isCloudAvailable: Bool
    private(set) var uploads = 0
    init(isCloudAvailable: Bool) { self.isCloudAvailable = isCloudAvailable }
    func annotate(_ capture: Capture) {}
    func upload(_ capture: Capture) { uploads += 1 }
    func pin(_ capture: Capture) {}
    func trim(_ capture: Capture) {}
    var openInEditor: Set<UUID> = []
    func isOpenInAnEditor(_ id: UUID) -> Bool { openInEditor.contains(id) }
    private(set) var saved: [Capture] = []
    func captureDidSave(_ capture: Capture) { saved.append(capture) }
    private(set) var rewritten: [Capture] = []
    func captureWasRewritten(_ capture: Capture) { rewritten.append(capture) }
}

@MainActor
private final class FakeEditorHost: EditorHost {
    let isCloudAvailable: Bool
    init(isCloudAvailable: Bool) { self.isCloudAvailable = isCloudAvailable }
    func regularWindowDidOpen() {}
    func regularWindowDidClose() {}
    func editorDidFlatten(_ capture: Capture) {}
    func editorCopy(_ capture: Capture) {}
    func editorSave(_ capture: Capture, askingWhere: Bool) -> Capture? { nil }
    func editorUpload(_ capture: Capture) {}
    func editorPin(_ capture: Capture) {}
    func editorDragCopy(_ capture: Capture) -> URL? { nil }
    func editorDragEnded(_ capture: Capture, succeeded: Bool) {}
    func showError(_ message: String) {}
}

@MainActor
final class FakeActions: AppActions {
    let isCloudAvailable: Bool
    init(isCloudAvailable: Bool) { self.isCloudAvailable = isCloudAvailable }
    private(set) var controlVariantPauses: [(Bool, ControlVariantPause)] = []
    func setControlVariantsPaused(_ paused: Bool, for reason: ControlVariantPause) {
        controlVariantPauses.append((paused, reason))
    }
    func allInOne() {}
    private(set) var scrollingCaptureCount = 0
    func scrollingCapture() { scrollingCaptureCount += 1 }
    func captureArea() {}
    func captureAreaPrevious() {}
    var canCapturePreviousArea: Bool { false }
    func captureWindow() {}
    func captureFullscreen() {}
    func captureWithTimer() {}
    func captureText(lineBreaks: Bool?) {}
    private(set) var recordScreenCount = 0
    var isRecording = false
    func recordScreen() { recordScreenCount += 1 }
    func togglePauseRecording() {}
    func restartRecording() {}
    func openImage() {}
    func showCaptureHistory() {}
    private(set) var desktopIconsHidden = false
    func toggleDesktopIcons() { desktopIconsHidden.toggle() }
    func pinImageFromFile() {}
    func restoreRecentlyClosed() {}
    func closeAllOverlays() {}
    func togglePinnedVisibility() {}
    func closeAllPinned() {}
    func unlockAllPinned() {}
    func showSettings() {}
    func showAbout() {}
    func showPermissions() {}
    func showWelcomeGuide() {}
    func captureArea(then action: AfterCaptureAction) {}
    func annotateFromClipboard() {}
    func pinLastScreenshot() {}
    func annotateLastScreenshot() {}
    func toggleOverlays() {}
    func saveAllOverlays() {}
}
