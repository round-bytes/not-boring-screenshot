import XCTest
@testable import NotBoringScreenshot

final class EditorRegistryTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = try makeTempFolder("registry")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func capture() throws -> Capture {
        let id = UUID()
        let url = folder.appendingPathComponent("\(id.uuidString).png")
        try ImageFileWriter.writePNG(makeTestImage(width: 20, height: 10), scale: 1, to: url)
        return Capture(id: id, fileURL: url, pixelSize: CGSize(width: 20, height: 10), scale: 1, kind: .area,
                       screenRect: nil, displayID: 1, createdAt: Date(), savedURL: nil)
    }

    func testRegistryReturnsTheSameSessionForTheSameCapture() throws {
        let registry = EditorRegistry()
        let c = try capture()
        let a = try registry.session(for: c)
        let b = try registry.session(for: c)
        XCTAssertTrue(a.editor === b.editor)
        XCTAssertEqual(a.decoded.width, 20)
    }

    func testTheOriginalBaseSurvivesTheFileBeingFlattened() throws {
        let registry = EditorRegistry()
        let c = try capture()
        let a = try registry.session(for: c)
        try ImageFileWriter.writePNG(makeTestImage(width: 5, height: 5), scale: 1, to: c.fileURL)
        let b = try registry.session(for: c)
        XCTAssertEqual(b.decoded.width, 20, "the session keeps the original base")
        XCTAssertTrue(a.editor === b.editor)
    }

    func testDiscardForgetsTheSession() throws {
        let registry = EditorRegistry()
        let c = try capture()
        let a = try registry.session(for: c)
        registry.discard(id: c.id)
        XCTAssertFalse(registry.contains(id: c.id))
        let b = try registry.session(for: c)
        XCTAssertFalse(a.editor === b.editor)
    }
}
