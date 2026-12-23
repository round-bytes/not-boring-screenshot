import CoreText
import XCTest
@testable import NotBoringScreenshot

final class EditorFFITests: XCTestCase {
    private let none = Modifiers(shift: false, option: false, command: false)
    private let fullViewport = FfiViewport(source: FfiRect(x: 0, y: 0, w: 400, h: 300), outWidth: 400, outHeight: 300)

    private func makeEditor() throws -> Editor {
        try Editor(baseRgba: Data(count: 400 * 300 * 4), width: 400, height: 300, scale: 1)
    }

    func testEditorDrawsARectangleIntoASwiftOwnedBuffer() throws {
        let editor = try makeEditor()
        _ = editor.setTool(tool: .rectangle)
        _ = editor.pointerDown(p: FfiPoint(x: 10, y: 10), m: none, zoom: 1, clickCount: 1)
        _ = editor.pointerDrag(p: FfiPoint(x: 110, y: 60), m: none, zoom: 1)
        XCTAssertEqual(editor.pointerUp(p: FfiPoint(x: 110, y: 60), m: none, zoom: 1), .changed)
        var buf = Data(count: 400 * 300 * 4)
        try editor.renderOverlay(viewport: fullViewport, out: &buf)
        XCTAssertTrue(buf.contains { $0 != 0 })
        XCTAssertTrue(editor.canUndo())
    }

    func testWrongBufferSizeThrowsInsteadOfWriting() throws {
        let editor = try makeEditor()
        var small = Data(repeating: 7, count: 16)
        XCTAssertThrowsError(try editor.renderOverlay(viewport: fullViewport, out: &small)) {
            XCTAssertEqual($0 as? EditorError, .BufferSizeMismatch)
        }
        XCTAssertEqual(small, Data(repeating: 7, count: 16))
        XCTAssertThrowsError(try editor.renderFinal(out: &small)) {
            XCTAssertEqual($0 as? EditorError, .BufferSizeMismatch)
        }
        XCTAssertEqual(small, Data(repeating: 7, count: 16))
    }

    func testInvalidImageIsRejected() {
        XCTAssertThrowsError(try Editor(baseRgba: Data(count: 10), width: 400, height: 300, scale: 1)) {
            XCTAssertEqual($0 as? EditorError, .InvalidImage)
        }
    }

    func testTextToolAsksForAnInPlaceEditor() throws {
        let editor = try makeEditor()
        _ = editor.setTool(tool: .text)
        guard case let .beginTextEdit(request) = editor.pointerDown(p: FfiPoint(x: 40, y: 50), m: none, zoom: 1, clickCount: 1) else {
            return XCTFail("expected a text edit request")
        }
        XCTAssertNil(request.id)
        XCTAssertEqual(request.origin, FfiPoint(x: 40, y: 50))
        XCTAssertEqual(editor.commitText(id: nil, origin: request.origin, text: "Hi"), .changed)
        XCTAssertEqual(editor.tool(), .select)
        XCTAssertNotNil(editor.selection())
    }

    func testBaseMaskRectsCoverRedactions() throws {
        let editor = try makeEditor()
        _ = editor.setTool(tool: .redaction)
        _ = editor.pointerDown(p: FfiPoint(x: 10.5, y: 10), m: none, zoom: 1, clickCount: 1)
        _ = editor.pointerUp(p: FfiPoint(x: 60, y: 40), m: none, zoom: 1)
        XCTAssertEqual(editor.baseMaskRects(), [FfiRect(x: 10, y: 10, w: 50, h: 30)])
    }

    /// The viewport render stays viewport-sized on a 6K image,
    /// first frame included.
    func testViewportRenderOfALargeImageIsViewportSized() throws {
        let (w, h) = (6016, 3384)
        let editor = try Editor(baseRgba: Data(count: w * h * 4), width: UInt32(w), height: UInt32(h), scale: 2)
        for tool in [Tool.rectangle, .arrow] {
            _ = editor.setTool(tool: tool)
            _ = editor.pointerDown(p: FfiPoint(x: 500, y: 500), m: none, zoom: 0.2, clickCount: 1)
            _ = editor.pointerUp(p: FfiPoint(x: 3000, y: 2000), m: none, zoom: 0.2)
        }
        let viewport = FfiViewport(source: FfiRect(x: 0, y: 0, w: Float(w), h: Float(h)), outWidth: 1200, outHeight: 800)
        var buf = Data(count: 1200 * 800 * 4)
        var start = Date()
        try editor.renderOverlay(viewport: viewport, out: &buf)
        var elapsed = Date().timeIntervalSince(start)
        XCTAssertEqual(buf.count, 1200 * 800 * 4)
        XCTAssertLessThan(elapsed, 0.1, "first viewport render took \(Int(elapsed * 1000)) ms")

        // A large blur is computed once at full resolution, then cached.
        _ = editor.setRedactionStyle(style: .blur)
        _ = editor.setTool(tool: .redaction)
        _ = editor.pointerDown(p: FfiPoint(x: 500, y: 500), m: none, zoom: 0.2, clickCount: 1)
        _ = editor.pointerUp(p: FfiPoint(x: 3000, y: 2000), m: none, zoom: 0.2)
        try editor.renderOverlay(viewport: viewport, out: &buf)
        start = Date()
        try editor.renderOverlay(viewport: viewport, out: &buf)
        elapsed = Date().timeIntervalSince(start)
        XCTAssertLessThan(elapsed, 0.1, "cached viewport render took \(Int(elapsed * 1000)) ms")
    }

    func testDefaultFontRegistersWithCoreText() throws {
        let descriptor = try XCTUnwrap(CTFontManagerCreateFontDescriptorFromData(defaultFontData() as CFData))
        let family = CTFontDescriptorCopyAttribute(descriptor, kCTFontFamilyNameAttribute) as? String
        XCTAssertEqual(family, defaultFontFamily())
        XCTAssertEqual(CoreBridge.defaultFont(size: 18).familyName, defaultFontFamily())
    }
}
