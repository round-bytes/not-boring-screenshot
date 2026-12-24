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

    override func setUp() async throws {
        tmp = try makeTempFolder("CloudSwitchTests")
        suiteName = "CloudSwitchTests.\(UUID().uuidString)"
        settings = AppSettings(defaults: UserDefaults(suiteName: suiteName)!)
        pasteboard = makeTestPasteboard()
    }

    override func tearDown() async throws {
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
    func isOpenInAnEditor(_ id: UUID) -> Bool { false }
    private(set) var saved: [Capture] = []
    func captureDidSave(_ capture: Capture) { saved.append(capture) }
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
