import AppKit
import XCTest
@testable import NotBoringScreenshot

/// Captures kept on disk. Everything here is in a temporary folder.
@MainActor
final class HistoryStoreTests: XCTestCase {
    private var tmp: URL!
    private var root: URL!
    private var session: CaptureStore!
    private var retention = HistoryRetention.week1
    private var now = Date(timeIntervalSince1970: 1_800_000_000)
    private var history: HistoryStore!

    override func setUp() async throws {
        tmp = try makeTempFolder("HistoryStoreTests")
        root = tmp.appendingPathComponent("Support/History")
        session = CaptureStore(root: tmp.appendingPathComponent("Captures"))
        history = open()
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: tmp)
    }

    private func open() -> HistoryStore {
        HistoryStore(root: root, retention: { [unowned self] in retention }, now: { [unowned self] in now })
    }

    /// A capture taken `ago` seconds before now, `width` pixels wide.
    private func capture(ago: TimeInterval = 0, width: Int = 20) throws -> Capture {
        let id = UUID(), url = session.newFileURL(id: id)
        try ImageFileWriter.writePNG(makeTestImage(width: width), scale: 2, to: url)
        return Capture(id: id, fileURL: url, pixelSize: CGSize(width: width, height: 10), scale: 2, kind: .window, screenRect: nil,
                       displayID: 1, createdAt: now.addingTimeInterval(-ago), savedURL: nil)
    }

    private func file(_ id: UUID) -> URL { root.appendingPathComponent("\(id.uuidString).png") }
    private var filesOnDisk: Set<String> { Set((try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []) }
    private let day: TimeInterval = 24 * 3600

    func testRecordAddsNewestFirst() throws {
        let old = try capture(ago: 60), new = try capture(ago: 5), middle = try capture(ago: 30)
        [old, new, middle].forEach { history.record($0) }
        XCTAssertEqual(history.entries.map(\.id), [new.id, middle.id, old.id])
        let entry = try XCTUnwrap(history.entries.first)
        XCTAssertEqual(entry.kind, .window); XCTAssertEqual(entry.pixelSize, CGSize(width: 20, height: 10)); XCTAssertEqual(entry.scale, 2)
        XCTAssertEqual(try Data(contentsOf: file(new.id)), try Data(contentsOf: new.fileURL))
    }

    func testReRecordingAfterAnEditReplacesThePixels() throws {
        let original = try capture()
        history.record(original)
        let before = try Data(contentsOf: file(original.id))
        // The edit rewrites the session file, as the editor does.
        try ImageFileWriter.writePNG(makeTestImage(width: 8, height: 4), scale: 2, to: original.fileURL)
        history.record(original.rewritten(pixelSize: CGSize(width: 8, height: 4)))
        XCTAssertEqual(history.entries.count, 1); XCTAssertEqual(history.entries[0].pixelSize, CGSize(width: 8, height: 4))
        XCTAssertEqual(filesOnDisk, ["index.json", "\(original.id.uuidString).png"])
        for name in filesOnDisk { XCTAssertNotEqual(try Data(contentsOf: root.appendingPathComponent(name)), before, "the earlier pixels are gone") }
    }

    /// When the new pixels cannot be kept, neither are the old ones.
    func testAFailedReRecordDropsTheEntry() throws {
        let original = try capture()
        history.record(original)
        try FileManager.default.removeItem(at: original.fileURL)
        history.record(original)
        XCTAssertTrue(history.entries.isEmpty); XCTAssertFalse(filesOnDisk.contains("\(original.id.uuidString).png"))
    }

    func testPurgeRemovesEntriesOlderThanRetention() throws {
        let old = try capture(ago: 0), new = try capture(ago: 0)
        history.record(old)
        now += 6 * day
        var later = new
        later = Capture(id: new.id, fileURL: new.fileURL, pixelSize: new.pixelSize, scale: 2, kind: .area, screenRect: nil, displayID: 1,
                        createdAt: now, savedURL: nil)
        history.record(later)
        history.purge()
        XCTAssertEqual(history.entries.count, 2, "six days are less than a week")
        now += 2 * day
        history.purge()
        XCTAssertEqual(history.entries.map(\.id), [new.id])
        XCTAssertEqual(filesOnDisk, ["index.json", "\(new.id.uuidString).png"])
    }

    func testRetentionStops() {
        XCTAssertEqual(HistoryRetention.allCases.map(\.title), ["Never", "1 day", "3 days", "1 week", "1 month"])
        XCTAssertEqual(HistoryRetention.allCases.map(\.seconds), [nil, day, 3 * day, 7 * day, 30 * day])
    }

    /// Through the settings, as the slider does it.
    func testLoweringRetentionPurgesAtOnce() throws {
        let suite = "HistoryStoreTests.\(UUID().uuidString)"
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: UserDefaults(suiteName: suite)!)
        XCTAssertEqual(settings.historyRetention, .week1)
        let env = AppEnvironment(settings: settings, permission: FakePermission(), historyRoot: root)
        now = Date()
        let old = try capture(ago: 2 * day), new = try capture(ago: 60)
        [old, new].forEach { env.recordCapture($0) }
        XCTAssertEqual(env.history.entries.count, 2)
        settings.historyRetention = .day1
        XCTAssertEqual(env.history.entries.map(\.id), [new.id], "in the same moment")
        XCTAssertFalse(filesOnDisk.contains("\(old.id.uuidString).png"))
        settings.historyRetention = .never
        XCTAssertEqual(filesOnDisk, [])
        XCTAssertEqual(AppSettings(defaults: UserDefaults(suiteName: suite)!).historyRetention, .never)
    }

    func testNeverRecordsNothingAndClearsExisting() throws {
        history.record(try capture())
        retention = .never
        history.purge()
        XCTAssertTrue(history.entries.isEmpty); XCTAssertEqual(filesOnDisk, [])
        history.record(try capture())
        XCTAssertTrue(history.entries.isEmpty); XCTAssertEqual(filesOnDisk, [])
    }

    func testClearLeavesNoFiles() throws {
        for _ in 0..<3 { history.record(try capture()) }
        // Left over from an interrupted write.
        try Data([1]).write(to: root.appendingPathComponent(".new-\(UUID().uuidString)"))
        history.clear()
        XCTAssertTrue(history.entries.isEmpty); XCTAssertEqual(filesOnDisk, [])
        XCTAssertTrue(open().entries.isEmpty)
    }

    func testRemoveDeletesTheFile() throws {
        let a = try capture(), b = try capture(ago: 1)
        [a, b].forEach { history.record($0) }
        history.remove(a.id)
        XCTAssertEqual(history.entries.map(\.id), [b.id]); XCTAssertFalse(filesOnDisk.contains("\(a.id.uuidString).png"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: a.fileURL.path), "the session's own file is not touched")
    }

    func testTheAppItWasTakenInIsKept() throws {
        let capture = try capture()
        history.record(capture, sourceApp: "com.example.first")
        // Recorded again after an edit, made in another app.
        history.record(capture, sourceApp: "com.example.second")
        XCTAssertEqual(history.entries.first?.sourceApp, "com.example.first")
        XCTAssertEqual(open().entries.first?.sourceApp, "com.example.first", "after a relaunch")
    }

    func testRestoreMakesAnIndependentSessionCopy() throws {
        let original = try capture(ago: 60)
        history.record(original.saved(at: tmp.appendingPathComponent("gone.png")))
        try FileManager.default.removeItem(at: original.fileURL)
        let restored = try history.capture(for: original.id, into: session)
        XCTAssertEqual(restored.id, original.id); XCTAssertEqual(restored.createdAt, original.createdAt)
        XCTAssertEqual(restored.pixelSize, original.pixelSize); XCTAssertEqual(restored.kind, .window)
        XCTAssertNil(restored.savedURL, "the saved file is no longer there")
        let kept = try Data(contentsOf: file(original.id))
        XCTAssertEqual(try Data(contentsOf: restored.fileURL), kept)
        XCTAssertEqual(try session.purge(olderThan: day, now: Date()), 0, "its session day begins now")
        try ImageFileWriter.writePNG(makeTestImage(width: 6), scale: 2, to: restored.fileURL)
        XCTAssertEqual(try Data(contentsOf: file(original.id)), kept, "until it is recorded again")
        XCTAssertThrowsError(try history.capture(for: UUID(), into: session))
    }

    func testWhereItWasSavedIsRemembered() throws {
        let saved = tmp.appendingPathComponent("saved.png")
        let original = try capture()
        history.record(original)
        try FileManager.default.copyItem(at: original.fileURL, to: saved)
        history.noteSaved(original.saved(at: saved))
        XCTAssertEqual(history.entries[0].savedPath, saved.path)
        XCTAssertEqual(open().entries[0].savedPath, saved.path)
        XCTAssertEqual(try history.capture(for: original.id, into: session).savedURL?.path, saved.path)
        // After an edit that file is an earlier version: not shown, but
        // Save still replaces it.
        history.record(original.saved(at: saved).rewritten(pixelSize: original.pixelSize))
        XCTAssertNil(history.entries[0].savedPath)
        let restored = try history.capture(for: original.id, into: session)
        XCTAssertNil(restored.savedURL); XCTAssertEqual(restored.staleSavedURL?.path, saved.path)
    }

    func testIndexSurvivesRelaunch() throws {
        let a = try capture(ago: 10), b = try capture(ago: 5)
        [a, b].forEach { history.record($0) }
        XCTAssertEqual(open().entries, history.entries)
        // A file removed by hand is not listed.
        try FileManager.default.removeItem(at: file(a.id))
        XCTAssertEqual(open().entries.map(\.id), [b.id])
    }

    func testCorruptIndexIsRebuiltFromFilesNotACrash() throws {
        let a = try capture(ago: 600, width: 30), b = try capture(ago: 5)
        [a, b].forEach { history.record($0) }
        try Data("not json".utf8).write(to: root.appendingPathComponent("index.json"))
        try Data("not a picture".utf8).write(to: file(UUID()))
        let again = open()
        XCTAssertEqual(again.entries.map(\.id), [b.id, a.id], "in order: a file keeps its capture's date")
        XCTAssertEqual(again.entries[1].createdAt.timeIntervalSince(a.createdAt), 0, accuracy: 1)
        XCTAssertEqual(again.entries[1].pixelSize, CGSize(width: 30, height: 10)); XCTAssertEqual(again.entries[1].scale, 2)
        now += 8 * day
        again.purge()
        XCTAssertEqual(filesOnDisk.filter { $0.hasSuffix(".png") }, [], "and still ages, the unreadable one included")
    }

    func testFilesAreOwnerOnly() throws {
        let a = try capture()
        history.record(a)
        func permissions(_ url: URL) throws -> Int { try XCTUnwrap(FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int) }
        XCTAssertEqual(try permissions(root), 0o700)
        for name in filesOnDisk { XCTAssertEqual(try permissions(root.appendingPathComponent(name)), 0o600, name) }
        history.record(a)
        XCTAssertEqual(try permissions(file(a.id)), 0o600)
        XCTAssertEqual(try root.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
    }
}

/// History as the rest of the app feeds and uses it.
@MainActor
final class HistoryInAppTests: XCTestCase {
    private var tmp: URL!
    private var suiteName: String!
    private var settings: AppSettings!
    private var env: AppEnvironment!

    override func setUp() async throws {
        tmp = try makeTempFolder("HistoryInAppTests")
        suiteName = "HistoryInAppTests.\(UUID().uuidString)"
        settings = AppSettings(defaults: UserDefaults(suiteName: suiteName)!)
        settings.saveFolder = tmp
        env = AppEnvironment(settings: settings, permission: FakePermission(), historyRoot: tmp.appendingPathComponent("History"),
                             captureRoot: tmp.appendingPathComponent("Captures"))
    }

    override func tearDown() async throws {
        env.closeAllOverlays(); env.closeAllPinned()
        env = nil
        UserDefaults().removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: tmp)
    }

    private func capture(_ kind: CaptureKind = .area) throws -> Capture {
        let id = UUID(), url = env.store.newFileURL(id: id)
        try ImageFileWriter.writePNG(makeTestImage(width: 60, height: 40), scale: 1, to: url)
        return Capture(id: id, fileURL: url, pixelSize: CGSize(width: 60, height: 40), scale: 1, kind: kind, screenRect: nil,
                       displayID: CGMainDisplayID(), createdAt: Date(), savedURL: nil)
    }

    func testCopyOnlyAndOCRCapturesAreNotRecorded() async throws {
        let pasteboard = makeTestPasteboard()
        defer { pasteboard.releaseGlobally() }
        let permission = FakePermission(); permission.isGranted = true
        let selection = FakeSelection()
        selection.result = .area(rect: CGRect(x: 0, y: 0, width: 50, height: 50), displayID: 1, screenFrame: CGRect(x: 0, y: 0, width: 1440, height: 900))
        let presenter = FakePresenter()
        let coordinator = CaptureCoordinator(
            capturer: FakeCapturer(), permission: permission, permissionUI: FakePermissionUI(), selection: selection, presenter: presenter,
            errors: FakeErrors(), store: env.store, settings: settings,
            actions: CaptureActions(settings: settings, pasteboard: pasteboard, savePanel: FakeSavePanel()),
            currentDisplay: { (id: 1, frame: CGRect(x: 0, y: 0, width: 1440, height: 900)) }, isControlDown: { false },
            displays: FakeDisplays(), sound: FakeSound(), recognizeText: { _, _ in })
        coordinator.onCaptured = { [unowned self] in env.recordCapture($0, disposition: $1) }
        coordinator.onSaved = { [unowned self] in env.history.noteSaved($0) }
        await coordinator.start(.area, disposition: .only(.copy))
        await coordinator.startText()
        XCTAssertEqual(env.history.entries, [])
        XCTAssertEqual(env.recentCaptures.count, 1, "a copied one is still the last screenshot")
        settings.saveAfterCapture = true
        await coordinator.start(.area)
        XCTAssertEqual(env.history.entries.map(\.id), [presenter.presented[0].id])
        XCTAssertEqual(env.history.entries[0].savedPath, presenter.presented[0].savedURL?.path)
        await coordinator.start(.fullscreen, disposition: .only(.save))
        XCTAssertEqual(env.history.entries.count, 2)
    }

    /// Covering something up in the editor covers it in history too.
    func testAnEditReachesHistoryWithEveryExport() async throws {
        let c = try capture()
        env.recordCapture(c)
        let url = env.history.fileURL(for: c.id)
        let before = try Data(contentsOf: url)
        env.annotate(c)
        let editor = try XCTUnwrap(env.openEditor(for: c.id))
        defer { editor.close() }
        _ = editor.editor.setTool(tool: .filledRectangle)
        let none = Modifiers(shift: false, option: false, command: false)
        _ = editor.editor.pointerDown(p: FfiPoint(x: 5, y: 5), m: none, zoom: 1, clickCount: 1)
        _ = editor.editor.pointerUp(p: FfiPoint(x: 50, y: 30), m: none, zoom: 1)
        editor.saveCapture(nil)
        for _ in 0..<200 where env.history.entries.first?.savedPath == nil { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertNotNil(env.history.entries.first?.savedPath, "and it knows where the edit was saved")
        XCTAssertNotEqual(try Data(contentsOf: url), before)
        XCTAssertEqual(try Data(contentsOf: url), try Data(contentsOf: c.fileURL))
    }

    func testAnImportedImageStaysOutEvenWhenEdited() throws {
        env.editorDidFlatten(try capture(.imported))
        XCTAssertEqual(env.history.entries, [])
        // And so does a capture whose entry was deleted.
        let c = try capture()
        env.recordCapture(c)
        env.history.remove(c.id)
        env.editorDidFlatten(c)
        XCTAssertEqual(env.history.entries, [])
    }

    func testDeletingACardDeletesItsEntryAndClosingDoesNot() throws {
        let closed = try capture(), deleted = try capture()
        for c in [closed, deleted] { env.recordCapture(c); env.present(c) }
        env.quickAccess.close(id: closed.id)
        XCTAssertEqual(env.history.entries.count, 2)
        let menu = env.quickAccess.thumbnailMenu(deleted.id)
        let item = try XCTUnwrap(menu.item(withTitle: "Delete"))
        XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(item.action), to: item.target, from: item))
        XCTAssertEqual(env.history.entries.map(\.id), [closed.id])
    }

    func testRestoringBringsBackOneCard() throws {
        let c = try capture()
        env.recordCapture(c); env.present(c)
        let entry = try XCTUnwrap(env.history.entries.first)
        env.quickAccess.close(id: c.id)
        env.perform(.restore, on: entry)
        XCTAssertTrue(env.quickAccess.isShowing(id: c.id))
        env.perform(.restore, on: entry)
        XCTAssertEqual(env.quickAccess.panels.count, 1)
        env.quickAccess.close(id: c.id)
        env.restoreRecentlyClosed(); env.restoreRecentlyClosed()
        XCTAssertEqual(env.quickAccess.panels.count, 1, "not twice in the recently closed ones")

        // After a relaunch only history has it.
        let later = AppEnvironment(settings: settings, permission: FakePermission(), historyRoot: tmp.appendingPathComponent("History"),
                                   captureRoot: tmp.appendingPathComponent("Later"))
        later.perform(.pin, on: entry)
        XCTAssertEqual(later.pins.panels.map(\.capture.id), [c.id])
        later.perform(.restore, on: entry)
        XCTAssertTrue(later.quickAccess.isShowing(id: c.id))
        later.perform(.save, on: entry)
        let saved = try XCTUnwrap(later.history.entries.first?.savedPath)
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: saved)), try Data(contentsOf: later.history.fileURL(for: c.id)))
        later.closeAllOverlays(); later.closeAllPinned()
        later.perform(.delete, on: entry)
        XCTAssertEqual(later.history.entries, [])
    }
}

/// The window. Never shown under tests.
@MainActor
final class HistoryWindowTests: XCTestCase {
    private var tmp: URL!
    private var retention = HistoryRetention.week1
    private var history: HistoryStore!
    private var window: HistoryWindowController!
    private var done: [(HistoryAction, UUID)] = []
    private var openedSettings = 0
    private var savedFile: URL!

    override func setUp() async throws {
        tmp = try makeTempFolder("HistoryWindowTests")
        history = HistoryStore(root: tmp.appendingPathComponent("History"), retention: { [unowned self] in retention }, now: { Date() })
        savedFile = tmp.appendingPathComponent("saved.png")
        try Data([1]).write(to: savedFile)
        window = HistoryWindowController(history: history, retention: { [unowned self] in retention },
                                         setRetention: { [unowned self] in retention = $0; history.purge() },
                                         perform: { [unowned self] in done.append(($0, $1.id)) },
                                         openSettings: { [unowned self] in openedSettings += 1 })
        window.confirmClear = { $0(true) }
    }

    override func tearDown() async throws {
        window.close()
        try? FileManager.default.removeItem(at: tmp)
    }

    @discardableResult
    private func add(saved: Bool = false, ago: TimeInterval = 0) throws -> UUID {
        let id = UUID(), file = tmp.appendingPathComponent("\(id).png")
        try ImageFileWriter.writePNG(makeTestImage(), scale: 1, to: file)
        history.record(Capture(id: id, fileURL: file, pixelSize: CGSize(width: 20, height: 10), scale: 1, kind: .area, screenRect: nil,
                               displayID: 1, createdAt: Date(timeIntervalSinceNow: -ago), savedURL: saved ? savedFile : nil))
        return id
    }

    func testItListsTheEntriesAndFollowsThem() throws {
        window.show()
        XCTAssertEqual(window.emptyTitle, "No captures yet"); XCTAssertNil(window.emptyButtonTitle)
        let old = try add(ago: 60), new = try add()
        XCTAssertEqual(window.shown.map(\.id), [new, old]); XCTAssertNil(window.emptyTitle)
        history.remove(new)
        XCTAssertEqual(window.shown.map(\.id), [old])
    }

    func testTurnedOffItSaysSoAndOpensSettings() {
        retention = .never
        window.show()
        XCTAssertEqual(window.emptyTitle, "Capture history is off")
        XCTAssertEqual(window.emptyButtonTitle, "Open Settings")
        window.pressEmptyButton()
        XCTAssertEqual(openedSettings, 1)
    }

    func testReturnRestoresAndDeleteDeletes() throws {
        let id = try add()
        window.show()
        window.select(id)
        window.grid.keyDown(with: keyEvent("\r", keyCode: 36))
        window.grid.keyDown(with: keyEvent("\u{7f}", keyCode: 51))
        let commandC = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.command], timestamp: 0,
                                                      windowNumber: 0, context: nil, characters: "c", charactersIgnoringModifiers: "c",
                                                      isARepeat: false, keyCode: 8))
        XCTAssertTrue(window.grid.performKeyEquivalent(with: commandC))
        XCTAssertEqual(done.map(\.0), [.restore, .delete, .copy]); XCTAssertEqual(Set(done.map(\.1)), [id])
    }

    func testTheMenuOffersShowInFinderOnlyWhileTheFileExists() throws {
        let saved = try add(saved: true), unsaved = try add()
        window.show()
        XCTAssertEqual(window.menu(for: unsaved).items.filter { !$0.isSeparatorItem }.map(\.title), ["Open Annotation Tool…", "Pin to the Screen", "Quick Look", "Copy", "Restore", "Save", "Delete"])
        XCTAssertTrue(window.menu(for: saved).items.contains { $0.title == "Show in Finder" })
        try FileManager.default.removeItem(at: savedFile)
        XCTAssertFalse(window.menu(for: saved).items.contains { $0.title == "Show in Finder" })
        try XCTUnwrap(window.menu(for: saved).items.first { $0.title == "Restore" } as? ActionMenuItem).fire()
        XCTAssertEqual(done.map(\.0), [.restore])
    }

    func testTheMoreMenuKeepsHistoryAndClearsIt() throws {
        window.show()
        func items() -> [NSMenuItem] { window.moreMenu().items }
        func press(_ title: String) throws { try XCTUnwrap(items().first { $0.title == title } as? ActionMenuItem).fire() }
        XCTAssertEqual(items().map { $0.isSeparatorItem ? "-" : $0.title },
                       ["Keep History"] + HistoryRetention.allCases.map(\.title) + ["-", "Clear History…"])
        XCTAssertEqual(items().filter { $0.state == .on }.map(\.title), [HistoryRetention.week1.title])
        XCTAssertEqual(items().last?.isEnabled, false, "nothing to clear")

        let old = try add(ago: 2 * 24 * 3600), new = try add()
        XCTAssertEqual(items().last?.isEnabled, true)
        try press(HistoryRetention.month1.title)
        XCTAssertEqual(retention, .month1); XCTAssertEqual(window.shown.map(\.id), [new, old])
        try press(HistoryRetention.day1.title)
        XCTAssertEqual(window.shown.map(\.id), [new])

        window.confirmClear = { $0(false) }
        try press(HistoryRetention.never.title)
        XCTAssertEqual(retention, .day1, "keeping none clears it all, so it asks"); XCTAssertEqual(history.entries.count, 1)
        window.confirmClear = { $0(true) }
        try press(HistoryRetention.never.title)
        XCTAssertEqual(retention, .never); XCTAssertTrue(history.entries.isEmpty)
        XCTAssertEqual(window.emptyTitle, "Capture history is off")

        try press(HistoryRetention.week1.title)
        try add()
        try press("Clear History…")
        XCTAssertTrue(history.entries.isEmpty)
    }

    func testTheMenuShowsTheKeysTheStripAnswersTo() throws {
        let id = try add(), video = add(.video)
        window.show()
        let keys = window.menu(for: id).items.filter { !$0.keyEquivalent.isEmpty }
        XCTAssertEqual(keys.map(\.title), ["Open Annotation Tool…", "Quick Look", "Copy", "Restore", "Delete"])
        XCTAssertEqual(keys.map(\.keyEquivalent), ["e", " ", "c", "\r", "\u{8}"])
        XCTAssertEqual(window.menu(for: video).items.filter { !$0.isSeparatorItem }.map(\.title), ["Quick Look", "Copy", "Restore", "Save", "Delete"])
        window.select(id)
        let commandE = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.command], timestamp: 0,
                                                      windowNumber: 0, context: nil, characters: "e", charactersIgnoringModifiers: "e",
                                                      isARepeat: false, keyCode: 14))
        XCTAssertTrue(window.grid.performKeyEquivalent(with: commandE))
        XCTAssertEqual(done.map(\.0), [.annotate])
    }

    func testSpaceLooksCloserAndFollowsTheChosenCapture() throws {
        let old = try add(ago: 60), new = try add()
        window.show()
        let space = keyEvent(" ", keyCode: 49)
        window.grid.keyDown(with: space)
        XCTAssertEqual(window.quickLook.captureID, new)
        XCTAssertLessThanOrEqual(try XCTUnwrap(window.quickLook.panel).frame.maxY, try XCTUnwrap(window.window).frame.minY, "under the strip")
        window.select(old)
        window.collectionView(window.grid, didSelectItemsAt: window.grid.selectionIndexPaths)
        XCTAssertEqual(window.quickLook.captureID, old)
        history.remove(old)
        XCTAssertEqual(window.quickLook.captureID, new)
        window.grid.keyDown(with: space)
        XCTAssertNil(window.quickLook.captureID)
        window.grid.keyDown(with: space)
        window.window?.cancelOperation(nil)
        XCTAssertNil(window.quickLook.captureID); XCTAssertTrue(window.isOpen, "Esc puts the large look away first")
        window.grid.keyDown(with: space)
        window.close()
        XCTAssertNil(window.quickLook.captureID)
    }

    func testQuickLookFitsUnderTheStrip() throws {
        let visible = CGRect(x: 0, y: 0, width: 1470, height: 923), strip = HistoryWindowController.frame(in: visible)
        func frame(_ width: CGFloat, _ height: CGFloat) -> CGRect? {
            HistoryWindowController.quickLookFrame(for: CGSize(width: width, height: height), under: strip, in: visible)
        }
        XCTAssertEqual(frame(400, 250), CGRect(x: 535, y: 213, width: 400, height: 250), "no larger than it is")
        let long = try XCTUnwrap(frame(1000, 9000))
        XCTAssertEqual(long.height, 636); XCTAssertEqual(long.minY, 20)
        XCTAssertNil(frame(0, 0))
    }

    private func add(_ media: MediaType) -> UUID {
        let id = UUID(), file = tmp.appendingPathComponent("\(id).\(media.fileExtension)")
        try? Data([1]).write(to: file)
        history.record(Capture(id: id, fileURL: file, pixelSize: CGSize(width: 20, height: 10), scale: 1, kind: .recording, screenRect: nil,
                               displayID: 1, createdAt: Date(), savedURL: nil, media: media, duration: 3))
        return id
    }

    func testTheChipsShowOneKind() throws {
        let picture = try add(ago: 60), video = add(.video)
        window.show()
        XCTAssertEqual(window.chips.map(\.title), ["All", "Screenshots", "Videos", "GIFs"])
        XCTAssertEqual(window.shown.map(\.id), [video, picture])
        window.chips[1].performClick(nil)
        XCTAssertEqual(window.shown.map(\.id), [picture])
        XCTAssertEqual(window.selection?.id, picture)
        XCTAssertEqual(window.chips.map(\.state), [.off, .on, .off, .off])
        window.show(.videos)
        XCTAssertEqual(window.shown.map(\.id), [video])
        window.show(.gifs)
        XCTAssertEqual(window.emptyTitle, "No captures of this kind")
        window.show(.all)
        XCTAssertNil(window.emptyTitle)
    }

    func testTheNewestIsChosenAndADeletedOnesPlaceIsKept() throws {
        let old = try add(ago: 120), middle = try add(ago: 60), new = try add()
        window.show()
        XCTAssertEqual(window.selection?.id, new)
        window.select(middle)
        history.remove(middle)
        XCTAssertEqual(window.selection?.id, old)
    }

    func testDoubleClickAnnotatesAndARecordingComesBack() throws {
        let picture = try add(ago: 60), video = add(.video)
        window.show()
        window.select(picture)
        window.grid.onOpen?()
        window.select(video)
        window.grid.onOpen?()
        XCTAssertEqual(done.map(\.0), [.annotate, .restore])
        XCTAssertEqual(done.map(\.1), [picture, video])
    }

    func testTheChosenCardOffersRestoreAndShowsItsApp() throws {
        let id = try add()
        history.remove(id)
        let file = tmp.appendingPathComponent("app.png")
        try ImageFileWriter.writePNG(makeTestImage(), scale: 1, to: file)
        history.record(Capture(id: id, fileURL: file, pixelSize: CGSize(width: 20, height: 10), scale: 1, kind: .area, screenRect: nil,
                               displayID: 1, createdAt: Date(), savedURL: nil), sourceApp: "com.example.editor")
        let icon = NSImage(size: NSSize(width: 4, height: 4))
        window.appIcon = { $0 == "com.example.editor" ? icon : nil }
        window.show()
        let item = try XCTUnwrap(window.collectionView(window.grid, itemForRepresentedObjectAt: IndexPath(item: 0, section: 0)) as? HistoryItem)
        XCTAssertIdentical(item.tile.appIcon, icon)
        item.isSelected = false
        XCTAssertTrue(item.tile.restoreButton.isHidden)
        item.isSelected = true
        XCTAssertFalse(item.tile.restoreButton.isHidden)
        item.tile.restoreButton.performClick(nil)
        XCTAssertEqual(done.map(\.0), [.restore])
    }

    func testClearAsksFirst() throws {
        try add()
        window.show()
        window.confirmClear = { $0(false) }
        window.clearHistory(nil)
        XCTAssertEqual(history.entries.count, 1)
        window.confirmClear = { $0(true) }
        window.clearHistory(nil)
        XCTAssertEqual(history.entries.count, 0); XCTAssertEqual(window.shown.count, 0)
    }

    func testACaptureFillsItsTileFromItsMiddle() {
        let tile = CGSize(width: 200, height: 100)
        func shown(_ width: CGFloat, _ height: CGFloat) -> (part: CGRect, zoom: CGFloat) {
            HistoryTileLayout.shown(of: CGSize(width: width, height: height), in: tile)
        }
        XCTAssertEqual(shown(400, 200).part, CGRect(x: 0, y: 0, width: 400, height: 200)); XCTAssertEqual(shown(400, 200).zoom, 0.5)
        XCTAssertEqual(shown(400, 1000).part, CGRect(x: 0, y: 400, width: 400, height: 200))
        XCTAssertEqual(shown(1000, 200).part, CGRect(x: 300, y: 0, width: 400, height: 200))
        XCTAssertEqual(shown(40, 20).zoom, 5, "a small one is enlarged")
        XCTAssertEqual(shown(0, 0).part, .zero)
    }

    func testAnEditedCapturesPictureIsReadAgain() async throws {
        let id = try add()
        window.show()
        let first = await window.thumbnail(for: id)
        XCTAssertNotNil(first)
        let file = tmp.appendingPathComponent("edited.png")
        try ImageFileWriter.writePNG(makeTestImage(width: 6, height: 30), scale: 1, to: file)
        history.record(Capture(id: id, fileURL: file, pixelSize: CGSize(width: 6, height: 30), scale: 1, kind: .area, screenRect: nil, displayID: 1,
                               createdAt: Date(), savedURL: nil))
        let second = await window.thumbnail(for: id)
        XCTAssertEqual(second?.size.width, 6, "the new picture, not the old")
    }

    func testItIsAStripAcrossTheTopThatStaysOutOfCaptures() throws {
        let panel = try XCTUnwrap(window.window)
        XCTAssertFalse(CaptureVisibility.appearsInCaptures(panel))
        XCTAssertEqual(panel.level, .statusBar)
        XCTAssertTrue(panel.canBecomeKey)
        XCTAssertEqual(panel.title, "Capture History")
        XCTAssertEqual(HistoryWindowController.frame(in: CGRect(x: 0, y: 40, width: 1440, height: 860)),
                       CGRect(x: 40, y: 653, width: 1360, height: 240))
        window.show()
        panel.cancelOperation(nil)
        XCTAssertFalse(window.isOpen)
    }
}
