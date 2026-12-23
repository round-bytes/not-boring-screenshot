import AppKit
import XCTest
@testable import NotBoringScreenshot

final class CaptureActionsTests: XCTestCase {
    private var tmp: URL!
    private var folder: URL!
    private var missing: URL!
    private var pb: NSPasteboard!
    private var panel: FakeSavePanel!
    private var suiteName: String!
    private var settings: AppSettings!
    private var actions: CaptureActions!
    private var capture: Capture!

    override func setUpWithError() throws {
        tmp = try makeTempFolder("CaptureActionsTests")
        folder = tmp.appendingPathComponent("Saved", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        missing = URL(fileURLWithPath: "/nonexistent/nbs", isDirectory: true)
        pb = makeTestPasteboard()
        panel = FakeSavePanel()
        suiteName = "CaptureActionsTests.\(UUID().uuidString)"
        settings = AppSettings(defaults: UserDefaults(suiteName: suiteName)!)
        settings.saveFolder = folder
        actions = CaptureActions(settings: settings, pasteboard: pb, savePanel: panel)

        let file = tmp.appendingPathComponent("\(UUID().uuidString).png")
        try ImageFileWriter.writePNG(makeTestImage(), scale: 2, to: file)
        capture = Capture(id: UUID(), fileURL: file, pixelSize: CGSize(width: 20, height: 10), scale: 2, kind: .fullscreen,
                          screenRect: nil, displayID: 1, createdAt: Date(timeIntervalSince1970: 1_800_000_000), savedURL: nil)
    }

    override func tearDownWithError() throws {
        pb.releaseGlobally()
        UserDefaults().removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: tmp)
    }

    func testCopyPutsPNGAndFileURLOnPasteboard() {
        actions.copy(capture)
        XCTAssertNotNil(pb.data(forType: .png)); XCTAssertNotNil(pb.string(forType: .fileURL))
    }

    func testSaveCopiesIntoSaveFolderWithGeneratedName() throws {
        let url = try actions.save(capture)
        XCTAssertEqual(url?.deletingLastPathComponent().path, folder.path)
        XCTAssertEqual(url?.lastPathComponent, FileNaming.fileName(for: capture.createdAt, scale: 2, retinaSuffix: true))
        XCTAssertTrue(FileManager.default.fileExists(atPath: url!.path))
        XCTAssertEqual(panel.askCount, 0)
    }

    func testSavingTwiceDoesNotOverwrite() throws {
        let a = try actions.save(capture), b = try actions.save(capture)
        XCTAssertNotEqual(a, b)
    }

    func testSaveFallsBackToPanelWhenFolderIsMissing() throws {
        settings.saveFolder = URL(fileURLWithPath: "/nonexistent/nbs"); panel.url = tmp.appendingPathComponent("x.png")
        XCTAssertEqual(try actions.save(capture), panel.url); XCTAssertEqual(panel.askCount, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: panel.url!.path))
    }

    func testSaveReturnsNilWhenPanelCancelled() throws {
        panel.url = nil; settings.saveFolder = missing; XCTAssertNil(try actions.save(capture))
    }

    func testSaveAsAsksWithGeneratedName() throws {
        panel.url = tmp.appendingPathComponent("chosen.png")
        XCTAssertEqual(try actions.saveAs(capture), panel.url)
        XCTAssertEqual(panel.suggestedNames, [FileNaming.fileName(for: capture.createdAt, scale: 2, retinaSuffix: true)])
    }

    func testDeleteRemovesTheSessionFile() {
        actions.delete(capture)
        XCTAssertFalse(FileManager.default.fileExists(atPath: capture.fileURL.path))
    }
}
