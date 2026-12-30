import AppKit
import XCTest
@testable import NotBoringScreenshot

/// A capture saved from its thumbnail or a pin while its editor is open:
/// the editor must learn the saved location, so a later edit and Save
/// replaces that file instead of leaving the unedited one beside a new one.
@MainActor
final class SavedLocationSyncTests: XCTestCase {
    private var tmp: URL!
    private var folder: URL!
    private var suiteName: String!
    private var env: AppEnvironment!
    private var capture: Capture!

    override func setUp() async throws {
        tmp = try makeTempFolder("SavedLocationSyncTests")
        folder = tmp.appendingPathComponent("Saved", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        suiteName = "SavedLocationSyncTests.\(UUID().uuidString)"
        let settings = AppSettings(defaults: UserDefaults(suiteName: suiteName)!)
        settings.saveFolder = folder
        let permission = FakePermission()
        permission.isGranted = true
        env = AppEnvironment(settings: settings, permission: permission)
        let file = tmp.appendingPathComponent("\(UUID().uuidString).png")
        try ImageFileWriter.writePNG(makeTestImage(width: 60, height: 40), scale: 1, to: file)
        capture = Capture(id: UUID(), fileURL: file, pixelSize: CGSize(width: 60, height: 40), scale: 1, kind: .area,
                          screenRect: nil, displayID: CGMainDisplayID(), createdAt: Date(timeIntervalSince1970: 1_800_000_000),
                          savedURL: nil)
    }

    override func tearDown() async throws {
        env.openEditor(for: capture.id)?.close()
        env.closeAllOverlays()
        env.closeAllPinned()
        env = nil
        UserDefaults().removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: tmp)
    }

    private func savedFiles() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
    }

    /// Draws a filled black rectangle in the open editor.
    private func redact(in editor: EditorWindowController) {
        let none = Modifiers(shift: false, option: false, command: false)
        _ = editor.editor.setTool(tool: .filledRectangle)
        _ = editor.editor.setStyle(style: FfiStyle(color: FfiColor(r: 0, g: 0, b: 0, a: 255), strokeWidth: 8, filled: true,
                                                   textStyle: .plain, fontSize: 18, arrowStyle: .tapered,
                                                   counterStyle: .numbers, effectStrength: 0))
        _ = editor.editor.pointerDown(p: FfiPoint(x: 5, y: 5), m: none, zoom: 1, clickCount: 1)
        _ = editor.editor.pointerUp(p: FfiPoint(x: 40, y: 30), m: none, zoom: 1)
    }

    /// Saves from the editor and waits for its export to finish.
    private func saveFromEditor(_ editor: EditorWindowController, original: Data, savedURL: URL) async throws {
        editor.saveCapture(nil)
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline {
            if let data = try? Data(contentsOf: savedURL), data != original, editor.capture.savedURL != nil { return }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTFail("the editor's Save did not finish")
    }

    /// Closed meanwhile, Done would have nowhere to show the new picture, and
    /// Save and Close would have saved the one before the edit.
    func testAutoCloseWaitsForTheEditor() throws {
        let scheduler = FakeScheduler()
        env.quickAccess.schedule = { scheduler.schedule($0, $1) }
        env.settings.autoCloseEnabled = true; env.settings.autoCloseAction = .saveAndClose
        env.quickAccess.present(capture)
        env.annotate(capture)
        scheduler.fireAll()
        XCTAssertTrue(env.quickAccess.isShowing(id: capture.id)); XCTAssertEqual(try savedFiles(), [])
        env.openEditor(for: capture.id)?.close()
        XCTAssertEqual(scheduler.live.count, 1, "the whole time again")
        scheduler.fireAll()
        XCTAssertFalse(env.quickAccess.isShowing(id: capture.id)); XCTAssertEqual(try savedFiles().count, 1)
    }

    func testSaveFromTheThumbnailThenEditAndSaveReplacesTheEarlierFile() async throws {
        env.annotate(capture)
        let editor = try XCTUnwrap(env.openEditor(for: capture.id))
        env.quickAccess.present(capture)

        env.quickAccess.thumbnailSave(capture.id)               // the thumbnail's Save button
        let files = try savedFiles()
        XCTAssertEqual(files.count, 1)
        let savedURL = folder.appendingPathComponent(files[0])
        XCTAssertEqual(editor.capture.savedURL?.standardizedFileURL, savedURL.standardizedFileURL,
                       "the open editor learned where the thumbnail saved")
        let original = try Data(contentsOf: savedURL)

        redact(in: editor)
        try await saveFromEditor(editor, original: original, savedURL: savedURL)

        XCTAssertEqual(try savedFiles(), files, "the earlier file was replaced; no second file")
        XCTAssertEqual(try Data(contentsOf: savedURL), try Data(contentsOf: editor.capture.fileURL),
                       "the saved file holds the edited pixels")
    }

    func testSaveFromAPinThenEditAndSaveReplacesTheEarlierFile() async throws {
        let asking = FakeSavePanel()
        asking.url = folder.appendingPathComponent("Pinned.png")
        env.savePanel = asking
        env.annotate(capture)
        let editor = try XCTUnwrap(env.openEditor(for: capture.id))
        env.pin(capture)
        let panel = try XCTUnwrap(env.pins.panels.first { $0.capture.id == capture.id })

        env.pins.pinSave(panel)                                 // the pin's Save menu item
        XCTAssertEqual(asking.askCount, 1)
        let files = try savedFiles()
        XCTAssertEqual(files, ["Pinned.png"])
        guard files.count == 1 else { return }
        let savedURL = folder.appendingPathComponent(files[0])
        XCTAssertEqual(editor.capture.savedURL?.standardizedFileURL, savedURL.standardizedFileURL)
        XCTAssertEqual(panel.capture.savedURL?.standardizedFileURL, savedURL.standardizedFileURL,
                       "the pin keeps its saved location too")
        let original = try Data(contentsOf: savedURL)

        redact(in: editor)
        try await saveFromEditor(editor, original: original, savedURL: savedURL)
        XCTAssertEqual(try savedFiles(), files)
    }
}
