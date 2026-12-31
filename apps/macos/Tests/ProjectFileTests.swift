import AppKit
import XCTest
@testable import Openshot

/// Editable project files: what was drawn can still be changed after a save
/// and a reopen.
@MainActor
final class ProjectFileTests: XCTestCase {
    private var folder: URL!
    private var suiteName: String!
    private var env: AppEnvironment!

    override func setUp() async throws {
        folder = try makeTempFolder("ProjectFileTests")
        suiteName = "ProjectFileTests.\(UUID().uuidString)"
        let settings = AppSettings(defaults: UserDefaults(suiteName: suiteName)!)
        settings.saveFolder = folder
        let permission = FakePermission()
        permission.isGranted = true
        env = AppEnvironment(settings: settings, permission: permission)
    }

    override func tearDown() async throws {
        env.closeAllOverlays()
        env = nil
        UserDefaults().removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: folder)
    }

    private let none = Modifiers(shift: false, option: false, command: false)

    /// A 60 x 40 base with a redaction over part of it and an image added.
    private func makeSession() throws -> (editor: Editor, decoded: ImageCodec.Decoded) {
        let file = folder.appendingPathComponent("base.png")
        try ImageFileWriter.writePNG(makeTestImage(width: 60, height: 40), scale: 2, to: file)
        let decoded = try ImageCodec.decode(url: file)
        let editor = try Editor(baseRgba: decoded.rgba, width: 60, height: 40, scale: Float(decoded.scale))
        _ = editor.setTool(tool: .filledRectangle)
        _ = editor.pointerDown(p: FfiPoint(x: 5, y: 5), m: none, zoom: 1, clickCount: 1)
        _ = editor.pointerUp(p: FfiPoint(x: 30, y: 20), m: none, zoom: 1)
        let added = Data((0..<(10 * 8)).flatMap { _ -> [UInt8] in [200, 30, 40, 255] })
        _ = try editor.addImage(id: "other", rgba: added, width: 10, height: 8, scale: 2)
        return (editor, decoded)
    }

    private func rendered(_ editor: Editor) throws -> Data {
        let size = editor.finalSize()
        var out = Data(count: Int(size.width) * Int(size.height) * 4)
        try editor.renderFinal(out: &out)
        return out
    }

    func testAProjectOpensAsItWasSaved() throws {
        let session = try makeSession()
        let url = folder.appendingPathComponent("shot.openshotproject")
        try ProjectFile(editor: session.editor, decoded: session.decoded).write(to: url)

        let opened = try ProjectFile.read(url).open()
        XCTAssertEqual(opened.decoded.rgba, session.decoded.rgba, "the original pixels")
        XCTAssertEqual(opened.decoded.scale, 2)
        XCTAssertEqual(opened.editor.documentJson(), session.editor.documentJson())
        XCTAssertEqual(opened.editor.missingImages(), [])
        XCTAssertEqual(try rendered(opened.editor), try rendered(session.editor))
        XCTAssertFalse(opened.editor.canUndo())
    }

    func testAFileThatIsNoProjectOrTooNewIsRefused() throws {
        let url = folder.appendingPathComponent("bad.openshotproject")
        try Data("words".utf8).write(to: url)
        XCTAssertThrowsError(try ProjectFile.read(url))
        let session = try makeSession()
        var project = try ProjectFile(editor: session.editor, decoded: session.decoded)
        project.version = ProjectFile.currentVersion + 1
        try project.write(to: url)
        XCTAssertThrowsError(try ProjectFile.read(url))
    }

    func testTheAppOpensAProjectAndSaveWritesBackToIt() async throws {
        let session = try makeSession()
        let url = folder.appendingPathComponent("shot.openshotproject")
        try ProjectFile(editor: session.editor, decoded: session.decoded).write(to: url)

        let editor = try XCTUnwrap(env.openProject(at: url))
        defer { editor.close() }
        XCTAssertEqual(editor.projectURL, url)
        XCTAssertEqual(editor.editor.documentJson(), session.editor.documentJson())
        XCTAssertEqual(editor.addedImageSources.count, 1, "kept, so an undo can bring the image back")

        _ = editor.editor.setTool(tool: .filledRectangle)
        _ = editor.editor.pointerDown(p: FfiPoint(x: 35, y: 25), m: none, zoom: 1, clickCount: 1)
        _ = editor.editor.pointerUp(p: FfiPoint(x: 55, y: 35), m: none, zoom: 1)
        editor.saveCapture(nil)
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline, try ProjectFile.read(url).document == session.editor.documentJson() {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTAssertEqual(try ProjectFile.read(url).document, editor.editor.documentJson())
        XCTAssertNil(editor.capture.savedURL, "no image was written")
    }

    func testSaveAsOffersAProjectAndTheChosenNameFollows() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "Shot.png"
        let chooser = SaveFormatChooser(panel: panel, image: .png)
        XCTAssertEqual(chooser.popUp.itemTitles, ["PNG", "Editable Project"])
        chooser.popUp.selectItem(at: 1)
        chooser.choose(nil)
        XCTAssertEqual(panel.allowedContentTypes, [ProjectFile.type])
    }
}
