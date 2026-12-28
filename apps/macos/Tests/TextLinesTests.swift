import XCTest
@testable import NotBoringScreenshot

/// The text the highlighter fits itself to.
@MainActor
final class TextLinesTests: XCTestCase {
    private struct Found: TextLineFinding {
        var places: [CGRect]
        func lines(in image: CGImage) async -> [CGRect] { places }
    }

    func testVisionsBoxesBecomePixelsFromTheTop() {
        let box = CGRect(x: 0.25, y: 0.5, width: 0.5, height: 0.25)
        XCTAssertEqual(VisionTextLineFinder.pixels(box, width: 200, height: 100), CGRect(x: 50, y: 25, width: 100, height: 25))
    }

    func testALineOfTextIsFoundWhereItIs() async throws {
        let image = try XCTUnwrap(NSImage(size: NSSize(width: 400, height: 120), flipped: true) { bounds in
            NSColor.white.setFill()
            bounds.fill()
            NSAttributedString(string: "Highlight this line", attributes: [.font: NSFont.systemFont(ofSize: 28),
                                                                           .foregroundColor: NSColor.black])
                .draw(at: NSPoint(x: 20, y: 40))
            return true
        }.cgImage(forProposedRect: nil, context: nil, hints: [.ctm: AffineTransform.identity]))
        let lines = await VisionTextLineFinder().lines(in: image)
        let scale = CGFloat(image.width) / 400
        XCTAssertEqual(lines.count, 1)
        let line = try XCTUnwrap(lines.first)
        XCTAssertTrue(line.contains(CGPoint(x: 100 * scale, y: 56 * scale)), "\(line)")
        XCTAssertLessThan(line.height, 50 * scale)
    }

    func testPickingTheHighlighterHandsTheTextToTheEditor() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("shot.png")
        try ImageFileWriter.writePNG(makeTestImage(width: 200, height: 100), scale: 1, to: file)
        let capture = Capture(id: UUID(), fileURL: file, pixelSize: CGSize(width: 200, height: 100), scale: 1, kind: .area,
                              screenRect: nil, displayID: CGMainDisplayID(), createdAt: Date(), savedURL: nil)
        let controller = try EditorWindowController(capture: capture, registry: EditorRegistry(), host: nil)
        defer { controller.close() }
        controller.textLineFinder = Found(places: [CGRect(x: 20, y: 40, width: 120, height: 20)])
        controller.topBarChoseTool(.highlighter)
        await controller.textLineSearch?.value

        let none = Modifiers(shift: false, option: false, command: false)
        _ = controller.editor.pointerDown(p: FfiPoint(x: 30, y: 50), m: none, zoom: 1, clickCount: 1)
        _ = controller.editor.pointerDrag(p: FfiPoint(x: 90, y: 51), m: none, zoom: 1)
        _ = controller.editor.pointerUp(p: FfiPoint(x: 90, y: 51), m: none, zoom: 1)
        let document = controller.editor.documentJson()
        XCTAssertTrue(document.contains(#""h":24.0"#), document)
    }
}
