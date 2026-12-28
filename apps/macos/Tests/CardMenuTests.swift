import AppKit
import XCTest
@testable import NotBoringScreenshot

/// The card menu's changes to the picture and to the saved file.
@MainActor
final class CardMenuTests: XCTestCase {
    private var tmp: URL!
    private var suiteName: String!
    private var settings: AppSettings!
    private var hooks: FakeHooks!
    private var controller: QuickAccessController!

    override func setUp() async throws {
        tmp = try makeTempFolder("CardMenuTests")
        suiteName = "CardMenuTests.\(UUID().uuidString)"
        settings = AppSettings(defaults: UserDefaults(suiteName: suiteName)!)
        settings.saveFolder = tmp
        hooks = FakeHooks(isCloudAvailable: false)
        let actions = CaptureActions(settings: settings, pasteboard: NSPasteboard.withUniqueName(), savePanel: FakeSavePanel())
        controller = QuickAccessController(settings: settings, actions: actions, hooks: hooks)
        controller.schedule = { _, _ in {} }
    }

    override func tearDown() async throws {
        controller.closeAll()
        UserDefaults().removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: tmp)
    }

    /// A 2x picture, its left half red and its right half blue.
    private func capture(width: Int = 40, height: Int = 20, scale: CGFloat = 2, saved: URL? = nil) throws -> Capture {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width / 2, height: height))
        context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1))
        context.fill(CGRect(x: width / 2, y: 0, width: width / 2, height: height))
        let id = UUID(), file = tmp.appendingPathComponent("\(id).png")
        try ImageFileWriter.writePNG(context.makeImage()!, scale: scale, to: file)
        return Capture(id: id, fileURL: file, pixelSize: CGSize(width: width, height: height), scale: scale, kind: .area,
                       screenRect: nil, displayID: CGMainDisplayID(), createdAt: Date(), savedURL: saved)
    }

    private func titles(_ id: UUID) -> [String] {
        controller.thumbnailMenu(id).items.filter { !$0.isSeparatorItem }.map(\.title)
    }

    private func choose(_ title: String, on id: UUID) throws {
        let item = try XCTUnwrap(controller.thumbnailMenu(id).items.first { $0.title == title }, "\(titles(id))")
        _ = (item.target as AnyObject?)?.perform(item.action, with: item)
    }

    func testTheMenuOffersWhatFitsTheCapture() throws {
        let one = try capture(scale: 1)
        controller.present(one)
        XCTAssertTrue(titles(one.id).contains("Flip Horizontally"))
        XCTAssertFalse(titles(one.id).contains("Scale Retina to 1x"), "already 1x")
        XCTAssertFalse(titles(one.id).contains("Move to Trash"), "nothing saved")
        XCTAssertFalse(titles(one.id).contains("Save All"), "one card")
        let two = try capture()
        controller.present(two)
        XCTAssertTrue(titles(two.id).contains("Scale Retina to 1x"))
        XCTAssertTrue(titles(two.id).contains("Save All"))
    }

    func testFlipMirrorsTheFileAndTheSavedCopyIsStale() throws {
        let saved = tmp.appendingPathComponent("kept.png")
        try Data([1]).write(to: saved)
        let c = try capture(saved: saved)
        controller.present(c)
        try choose("Flip Horizontally", on: c.id)
        let decoded = try ImageCodec.decode(url: c.fileURL)
        XCTAssertEqual(Array(decoded.rgba[0..<4]), [0, 0, 255, 255], "blue is on the left now")
        XCTAssertEqual(decoded.scale, 2)
        let now = try XCTUnwrap(controller.capture(id: c.id))
        XCTAssertNil(now.savedURL)
        XCTAssertEqual(now.staleSavedURL, saved)
        XCTAssertEqual(hooks.rewritten, [now])
    }

    func testScaleToOneXHalvesARetinaCapture() throws {
        let c = try capture()
        controller.present(c)
        try choose("Scale Retina to 1x", on: c.id)
        let decoded = try ImageCodec.decode(url: c.fileURL)
        XCTAssertEqual([decoded.width, decoded.height], [20, 10])
        XCTAssertEqual(decoded.scale, 1)
        XCTAssertEqual(controller.capture(id: c.id)?.pixelSize, CGSize(width: 20, height: 10))
        XCTAssertEqual(controller.capture(id: c.id)?.scale, 1)
    }

    func testTheChangesWaitWhileTheCaptureIsOpenOrUploading() throws {
        let c = try capture()
        controller.present(c)
        hooks.openInEditor = [c.id]
        for title in ["Flip Horizontally", "Scale Retina to 1x"] {
            let item = try XCTUnwrap(controller.thumbnailMenu(c.id).items.first { $0.title == title })
            XCTAssertFalse(item.isEnabled)
            XCTAssertEqual(item.toolTip, "Close the editor first")
        }
        hooks.openInEditor = []
        controller.isUploading = { _ in true }
        let item = try XCTUnwrap(controller.thumbnailMenu(c.id).items.first { $0.title == "Flip Horizontally" })
        XCTAssertFalse(item.isEnabled)
        XCTAssertEqual(item.toolTip, "Waits for the upload")
    }

    func testMoveToTrashTakesTheSavedFileAndTheCard() throws {
        let saved = tmp.appendingPathComponent("saved.png")
        try Data([1]).write(to: saved)
        let c = try capture(saved: saved)
        var trashed: [URL] = []
        controller.trash = { trashed.append($0) }
        var deleted: [UUID] = []
        controller.onDeleted = { deleted.append($0) }
        controller.present(c)
        try choose("Move to Trash", on: c.id)
        XCTAssertEqual(trashed, [saved])
        XCTAssertEqual(deleted, [c.id])
        XCTAssertNil(controller.capture(id: c.id))
    }

    func testAFileThatCannotBeTrashedKeepsItsCard() throws {
        let saved = tmp.appendingPathComponent("saved.png")
        try Data([1]).write(to: saved)
        let c = try capture(saved: saved)
        controller.trash = { _ in throw CocoaError(.fileWriteNoPermission) }
        controller.present(c)
        try choose("Move to Trash", on: c.id)
        XCTAssertNotNil(controller.capture(id: c.id))
        XCTAssertTrue(FileManager.default.fileExists(atPath: c.fileURL.path))
    }
}
