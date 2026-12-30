import AppKit
import XCTest
@testable import NotBoringScreenshot

/// Timers the test fires by hand.
@MainActor
final class FakeScheduler {
    private(set) var pending: [(delay: TimeInterval, work: () -> Void, cancelled: Bool)] = []

    func schedule(_ delay: TimeInterval, _ work: @escaping @MainActor () -> Void) -> () -> Void {
        let index = pending.count
        pending.append((delay, work, false))
        return { [weak self] in self?.pending[index].cancelled = true }
    }

    var live: [TimeInterval] { pending.filter { !$0.cancelled }.map(\.delay) }

    /// Runs every timer that is still live.
    func fireAll() {
        let due = pending.enumerated().filter { !$0.element.cancelled }
        for (index, _) in due { pending[index].cancelled = true }
        for (_, timer) in due { timer.work() }
    }
}

/// Settings › Quick Access.
@MainActor
final class QuickAccessSettingsTests: XCTestCase {
    private var tmp: URL!
    private var folder: URL!
    private var suiteName: String!
    private var settings: AppSettings!
    private var pasteboard: NSPasteboard!
    private var savePanel: FakeSavePanel!
    private var hooks: FakeHooks!
    private var errors: FakeErrors!
    private var scheduler: FakeScheduler!
    private var modifiers: NSEvent.ModifierFlags = []
    private var controller: QuickAccessController!

    override func setUp() async throws {
        tmp = try makeTempFolder("QuickAccessSettingsTests")
        folder = tmp.appendingPathComponent("Export", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        suiteName = "QuickAccessSettingsTests.\(UUID().uuidString)"
        settings = AppSettings(defaults: UserDefaults(suiteName: suiteName)!)
        settings.saveFolder = folder
        pasteboard = makeTestPasteboard()
        savePanel = FakeSavePanel()
        hooks = FakeHooks(isCloudAvailable: false)
        errors = FakeErrors()
        scheduler = FakeScheduler()
        controller = makeController()
    }

    override func tearDown() async throws {
        controller.closeAll()
        pasteboard.releaseGlobally()
        UserDefaults().removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: tmp)
    }

    private func makeController() -> QuickAccessController {
        let actions = CaptureActions(settings: settings, pasteboard: pasteboard, savePanel: savePanel)
        let controller = QuickAccessController(settings: settings, actions: actions, hooks: hooks)
        controller.errors = errors
        controller.schedule = { [scheduler] delay, work in scheduler!.schedule(delay, work) }
        controller.modifierFlags = { [unowned self] in self.modifiers }
        controller.dragCopies = DragCopyJanitor(store: CaptureStore(root: tmp.appendingPathComponent("Captures")),
                                                schedule: { _, _ in })
        return controller
    }

    private func capture() throws -> Capture {
        let file = tmp.appendingPathComponent("\(UUID().uuidString).png")
        try ImageFileWriter.writePNG(makeTestImage(width: 40, height: 30), scale: 1, to: file)
        return Capture(id: UUID(), fileURL: file, pixelSize: CGSize(width: 40, height: 30), scale: 1, kind: .area,
                       screenRect: nil, displayID: CGMainDisplayID(), createdAt: Date(), savedURL: nil)
    }

    private func exported() -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
    }

    // MARK: Global overlay actions (Settings › Shortcuts)

    func testSaveAllOverlaysSavesEveryThumbnail() throws {
        let a = try capture(), b = try capture(), c = try capture()
        [a, b, c].forEach(controller.present)
        controller.saveAll()
        XCTAssertEqual(exported().count, 3, "every card saved into the export location")
        XCTAssertEqual(savePanel.askCount, 0)
        XCTAssertEqual(hooks.saved.map(\.id), [a.id, b.id, c.id], "oldest first")
        XCTAssertFalse(controller.isShowing(id: a.id), "a saved card closes, as with its Save button")
        XCTAssertTrue(controller.contains(id: a.id), "and can still be restored")

        // Ask every time: the Save panel for each card.
        let d = try capture(), e = try capture()
        [d, e].forEach(controller.present)
        settings.saveButtonBehavior = .askEveryTime
        savePanel.url = nil                                         // cancelled: cards stay
        controller.saveAll()
        XCTAssertEqual(savePanel.askCount, 2)
        XCTAssertTrue(controller.isShowing(id: d.id))
    }

    func testHideShowOverlays() throws {
        let a = try capture()
        controller.present(a)
        controller.toggleVisibility()
        XCTAssertTrue(controller.isHidden)
        XCTAssertTrue(controller.isShowing(id: a.id), "hidden, not closed")
        controller.toggleVisibility()
        XCTAssertFalse(controller.isHidden)
        controller.toggleVisibility()
        controller.present(try capture())
        XCTAssertFalse(controller.isHidden, "a new capture shows the cards again")
    }

    /// While an area is chosen the cards are out of the way, and what the
    /// user hid stays hidden.
    func testCardsStandAsideForASelection() throws {
        let a = try capture()
        controller.present(a)
        controller.standAside(true)
        XCTAssertTrue(controller.isAside)
        XCTAssertTrue(controller.isShowing(id: a.id), "not closed")
        XCTAssertFalse(controller.isHidden, "not the user's doing")
        controller.standAside(false)
        XCTAssertFalse(controller.isAside)
        XCTAssertTrue(controller.showsCard(for: a.id))
        controller.toggleVisibility()
        controller.standAside(true)
        controller.standAside(false)
        XCTAssertTrue(controller.isHidden)
    }

    // MARK: Overlay size and placement

    func testOverlayScaleResizesTheLayout() async throws {
        let card = OverlayLayout.cardSize
        func scaled(_ k: CGFloat) -> CGSize {
            CGSize(width: (card.width * k).rounded(), height: (card.height * k).rounded())
        }
        let base = OverlayLayout.cardSize(scale: AppSettings.overlayScales[2])
        XCTAssertEqual(base, card)
        XCTAssertEqual(OverlayLayout.cardSize(scale: AppSettings.overlayScales[0]), scaled(0.7), "0.7×")
        XCTAssertEqual(OverlayLayout.cardSize(scale: AppSettings.overlayScales[4]), scaled(1.4), "1.4×")
        XCTAssertLessThan(scaled(0.7).width, card.width)
        XCTAssertGreaterThan(scaled(1.4).width, card.width)
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 875)
        let small = OverlayLayout.frames(count: 2, cardSize: OverlayLayout.cardSize(scale: 0.7), visibleFrame: screen, side: .left)
        XCTAssertEqual(small[1].minY, OverlayLayout.margin + scaled(0.7).height + OverlayLayout.spacing,
                       "cards stack by their scaled height")

        // Open cards take the new size at once.
        let c = try capture()
        controller.present(c)
        XCTAssertEqual(controller.panels[c.id]?.frame.size, base)
        settings.overlaySize = 4
        try await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(controller.panels[c.id]?.frame.size, scaled(1.4))
        XCTAssertEqual(controller.panels[c.id]?.thumbnail.frame.size, scaled(1.4))
    }

    func testActiveScreenPlacement() {
        XCTAssertEqual(OverlayLayout.display(for: 1, activeDisplay: 2, moveToActiveScreen: true), 2,
                       "on: the display the pointer was on")
        XCTAssertEqual(OverlayLayout.display(for: 1, activeDisplay: 2, moveToActiveScreen: false), 1,
                       "off: the display the capture came from")
        XCTAssertEqual(OverlayLayout.display(for: 1, activeDisplay: nil, moveToActiveScreen: true), 1)
    }

    // MARK: Auto-close

    func testAutoCloseSaveAndCloseSavesFirst() throws {
        settings.autoCloseEnabled = true
        settings.autoCloseAction = .saveAndClose
        settings.autoCloseInterval = .s10
        let c = try capture()
        controller.present(c)
        XCTAssertEqual(scheduler.live, [10])
        scheduler.fireAll()
        XCTAssertEqual(exported().count, 1, "saved to the export location")
        XCTAssertFalse(controller.isShowing(id: c.id))
        XCTAssertEqual(hooks.saved.count, 1, "an open editor learns where it went")
        XCTAssertEqual(savePanel.askCount, 0, "never asks")
    }

    func testAutoCloseKeepsTheThumbnailWhenSavingFails() throws {
        settings.autoCloseEnabled = true
        settings.autoCloseAction = .saveAndClose
        settings.saveFolder = tmp.appendingPathComponent("Gone", isDirectory: true)
        let c = try capture()
        controller.present(c)
        scheduler.fireAll()
        XCTAssertTrue(controller.isShowing(id: c.id), "the card stays")
        XCTAssertEqual(errors.messages.count, 1, "and the error is shown")
        XCTAssertEqual(savePanel.askCount, 0, "no panel pops up by itself")
    }

    func testAutoCloseCloseActionJustCloses() throws {
        settings.autoCloseEnabled = true
        settings.autoCloseAction = .close
        let c = try capture()
        controller.present(c)
        scheduler.fireAll()
        XCTAssertFalse(controller.isShowing(id: c.id))
        XCTAssertTrue(exported().isEmpty)
    }

    func testAutoCloseDisabledNeverCloses() throws {
        settings.autoCloseEnabled = false
        let c = try capture()
        controller.present(c)
        XCTAssertEqual(scheduler.live, [])
        scheduler.fireAll()
        XCTAssertTrue(controller.isShowing(id: c.id))
    }

    // MARK: Drag and drop

    func testDragOutClosesUnlessOptionIsHeld() throws {
        let kept = try capture(), closed = try capture()
        controller.present(kept)
        controller.present(closed)
        modifiers = [.option]
        controller.thumbnailDragEnded(kept.id, operation: .copy)
        XCTAssertTrue(controller.isShowing(id: kept.id), "Option at the drop keeps the card")
        modifiers = []
        controller.thumbnailDragEnded(closed.id, operation: .copy)
        XCTAssertFalse(controller.isShowing(id: closed.id))
        controller.thumbnailDragEnded(kept.id, operation: [])
        XCTAssertTrue(controller.isShowing(id: kept.id), "a cancelled drag never closes")
    }

    func testDragOutNeverClosesWhenTheSettingIsOff() throws {
        settings.closeAfterDragging = false
        let c = try capture()
        controller.present(c)
        controller.thumbnailDragEnded(c.id, operation: .copy)
        XCTAssertTrue(controller.isShowing(id: c.id))
    }

    // MARK: Save button and uploads

    func testSaveButtonAsksWhenConfigured() throws {
        savePanel.url = tmp.appendingPathComponent("asked.png")
        settings.saveButtonBehavior = .exportLocation
        let a = try capture()
        controller.present(a)
        controller.thumbnailSave(a.id)
        XCTAssertEqual([savePanel.askCount, exported().count], [0, 1], "export location")

        let b = try capture()
        controller.present(b)
        modifiers = [.option]
        controller.thumbnailSave(b.id)
        XCTAssertEqual([savePanel.askCount, exported().count], [1, 1], "Option-click asks")

        settings.saveButtonBehavior = .askEveryTime
        modifiers = []
        let c = try capture()
        controller.present(c)
        controller.thumbnailSave(c.id)
        XCTAssertEqual([savePanel.askCount, exported().count], [2, 1], "asks every time")

        let d = try capture()
        controller.present(d)
        modifiers = [.option]
        controller.thumbnailSave(d.id)
        XCTAssertEqual([savePanel.askCount, exported().count], [2, 2], "Option-click saves to the export location")
    }

    func testCloseAfterUploadingRowIsAbsentWhileCloudIsOff() {
        XCTAssertFalse(QuickAccessPane.rows(isCloudAvailable: false).contains(.cloudUpload))
        XCTAssertTrue(QuickAccessPane.rows(isCloudAvailable: true).contains(.cloudUpload))
    }

    func testCloseAfterUploadingWaitsForTheCopiedState() throws {
        hooks = FakeHooks(isCloudAvailable: true)
        controller = makeController()
        let c = try capture()
        controller.present(c)
        controller.setStatus(.done(link: "https://example.com", isPublic: true), for: c.id)
        XCTAssertEqual(scheduler.live, [QuickAccessController.closeAfterUploadDelay])
        scheduler.fireAll()
        XCTAssertFalse(controller.isShowing(id: c.id))

        settings.closeAfterUploading = false
        let d = try capture()
        controller.present(d)
        controller.setStatus(.done(link: "https://example.com", isPublic: true), for: d.id)
        XCTAssertEqual(scheduler.live, [], "auto-close is off, so the card stays")
    }
}
