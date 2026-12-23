import AppKit
import XCTest
@testable import NotBoringScreenshot

/// Edited pixels must never be paired with a file saved before the edit.
final class StaleSavedFileTests: XCTestCase {
    private var tmp: URL!
    private var folder: URL!
    private var pb: NSPasteboard!
    private var suiteName: String!
    private var actions: CaptureActions!
    private var capture: Capture!

    override func setUpWithError() throws {
        tmp = try makeTempFolder("StaleSavedFileTests")
        folder = tmp.appendingPathComponent("Saved", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        pb = makeTestPasteboard()
        suiteName = "StaleSavedFileTests.\(UUID().uuidString)"
        let settings = AppSettings(defaults: UserDefaults(suiteName: suiteName)!)
        settings.saveFolder = folder
        actions = CaptureActions(settings: settings, pasteboard: pb, savePanel: FakeSavePanel())
        let file = tmp.appendingPathComponent("\(UUID().uuidString).png")
        try ImageFileWriter.writePNG(makeTestImage(width: 40, height: 30), scale: 1, to: file)
        capture = Capture(id: UUID(), fileURL: file, pixelSize: CGSize(width: 40, height: 30), scale: 1, kind: .area,
                          screenRect: nil, displayID: 1, createdAt: Date(timeIntervalSince1970: 1_800_000_000), savedURL: nil)
    }

    override func tearDownWithError() throws {
        pb.releaseGlobally()
        UserDefaults().removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: tmp)
    }

    /// Redacts the session file through the editor's flatten path, as Copy,
    /// Save and Done do, and returns the capture the editor hands on.
    private func redact(_ capture: Capture) throws -> Capture {
        let decoded = try ImageCodec.decode(url: capture.fileURL)
        let editor = try Editor(baseRgba: decoded.rgba, width: UInt32(decoded.width), height: UInt32(decoded.height), scale: 1)
        let none = Modifiers(shift: false, option: false, command: false)
        _ = editor.setTool(tool: .rectangle)
        _ = editor.setStyle(style: FfiStyle(color: FfiColor(r: 0, g: 0, b: 0, a: 255), strokeWidth: 8, filled: true,
                                            textStyle: .plain, fontSize: 18, arrowStyle: .tapered,
                                            counterStyle: .numbers, effectStrength: 0))
        _ = editor.pointerDown(p: FfiPoint(x: 5, y: 5), m: none, zoom: 1, clickCount: 1)
        _ = editor.pointerUp(p: FfiPoint(x: 30, y: 25), m: none, zoom: 1)
        try EditorExport.flatten(editor: editor, decoded: decoded, to: capture.fileURL)
        let size = editor.finalSize()
        return capture.rewritten(pixelSize: CGSize(width: Int(size.width), height: Int(size.height)))
    }

    private func pasteboardFileURL() throws -> URL {
        try XCTUnwrap(URL(string: try XCTUnwrap(pb.string(forType: .fileURL))))
    }

    func testCopyAfterAnEditPairsTheRedactedPixelsWithTheirOwnFile() throws {
        let savedURL = try XCTUnwrap(try actions.save(capture))
        let original = try Data(contentsOf: savedURL)
        let edited = try redact(capture.saved(at: savedURL))
        actions.copy(edited)
        let png = try XCTUnwrap(pb.data(forType: .png))
        let pasted = try Data(contentsOf: try pasteboardFileURL())
        XCTAssertEqual(pasted, png, "the pasted file holds the same pixels as the pasted data")
        XCTAssertNotEqual(pasted, original, "and not the unredacted saved file")
    }

    func testCopyWithADifferentSavedFileUsesTheSessionFile() throws {
        var c = capture!
        let other = folder.appendingPathComponent("other.png")
        try ImageFileWriter.writePNG(makeTestImage(width: 5, height: 5), scale: 1, to: other)
        c.savedURL = other
        actions.copy(c)
        XCTAssertEqual(try pasteboardFileURL().standardizedFileURL, c.fileURL.standardizedFileURL)
    }

    func testCopyWithAMatchingSavedFileUsesTheSavedFile() throws {
        let savedURL = try XCTUnwrap(try actions.save(capture))
        actions.copy(capture.saved(at: savedURL))
        XCTAssertEqual(try pasteboardFileURL().standardizedFileURL, savedURL.standardizedFileURL)
    }

    func testARewrittenCaptureForgetsItsSavedLocation() throws {
        let savedURL = folder.appendingPathComponent("shot.png")
        let edited = capture.saved(at: savedURL).rewritten(pixelSize: CGSize(width: 10, height: 10))
        XCTAssertNil(edited.savedURL)
        XCTAssertEqual(edited.staleSavedURL, savedURL)
        XCTAssertEqual(edited.savedName, "shot.png", "drag copies keep the name")
        XCTAssertEqual(edited.pixelSize, CGSize(width: 10, height: 10))
        let again = edited.rewritten(pixelSize: CGSize(width: 10, height: 10))
        XCTAssertEqual(again.staleSavedURL, savedURL, "a second edit keeps the stale location")
    }

    func testSaveAfterAnEditReplacesTheEarlierFile() throws {
        let savedURL = try XCTUnwrap(try actions.save(capture))
        let edited = try redact(capture.saved(at: savedURL))
        let url = try XCTUnwrap(try actions.save(edited))
        XCTAssertEqual(url, savedURL)
        XCTAssertEqual(try Data(contentsOf: url), try Data(contentsOf: edited.fileURL))
        let saved = edited.saved(at: url)
        XCTAssertEqual(saved.savedURL, url)
        XCTAssertNil(saved.staleSavedURL)
        let files = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        XCTAssertEqual(files, [savedURL.lastPathComponent], "no second file and no leftover temporary")
    }

    func testSaveAfterAnEditMakesANewFileWhenTheEarlierOneIsGone() throws {
        let savedURL = try XCTUnwrap(try actions.save(capture))
        let edited = try redact(capture.saved(at: savedURL))
        try FileManager.default.removeItem(at: savedURL)
        let url = try XCTUnwrap(try actions.save(edited))
        XCTAssertEqual(url.deletingLastPathComponent().path, folder.path)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        XCTAssertEqual(try Data(contentsOf: url), try Data(contentsOf: edited.fileURL))
    }
}
