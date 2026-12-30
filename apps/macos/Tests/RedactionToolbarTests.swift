import AppKit
import XCTest
@testable import NotBoringScreenshot

/// The editor's one Redaction tool, its three styles, Filled Rectangle and
/// the tool size keys.
@MainActor
final class RedactionToolbarTests: XCTestCase {
    private var folder: URL!
    private let none = Modifiers(shift: false, option: false, command: false)

    override func setUp() async throws {
        folder = try makeTempFolder("RedactionToolbarTests")
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func makeController() throws -> EditorWindowController {
        let file = folder.appendingPathComponent("\(UUID().uuidString).png")
        try ImageFileWriter.writePNG(makeTestImage(width: 200, height: 100), scale: 1, to: file)
        let capture = Capture(id: UUID(), fileURL: file, pixelSize: CGSize(width: 200, height: 100), scale: 1, kind: .area,
                              screenRect: nil, displayID: CGMainDisplayID(), createdAt: Date(), savedURL: nil)
        let controller = try EditorWindowController(capture: capture, registry: EditorRegistry(), host: nil)
        addTeardownBlock { controller.close() }
        return controller
    }

    private func drag(_ controller: EditorWindowController, from a: FfiPoint, to b: FfiPoint) {
        _ = controller.editor.pointerDown(p: a, m: none, zoom: 1, clickCount: 1)
        _ = controller.editor.pointerUp(p: b, m: none, zoom: 1)
        controller.canvasDidChange(controller.canvas)
    }

    func testToolbarHasOneRedactionItem() throws {
        let tools = EditorTools.all.map(\.tool)
        XCTAssertEqual(tools.filter { $0 == .redaction }.count, 1)
        let names = EditorTools.all.map(\.name)
        XCTAssertFalse(names.contains("Blur")); XCTAssertFalse(names.contains("Pixelate"))
        XCTAssertEqual(names.first, "Move")
        XCTAssertTrue(names.contains("Draw")); XCTAssertFalse(names.contains("Pencil"))
        let rectangle = try XCTUnwrap(tools.firstIndex(of: .rectangle))
        XCTAssertEqual(tools[rectangle + 1], .filledRectangle, "Filled Rectangle follows Rectangle")
        XCTAssertEqual(EditorTools.redactionStyles.map(\.name), ["Pixelate", "Blur (secure)", "Blur (smooth)", "Black Out"])

        let controller = try makeController()
        XCTAssertEqual(controller.topBar.strip.tools.filter { $0 == .redaction }.count, 1)
        XCTAssertTrue(controller.perform(.toolRedaction))
        XCTAssertEqual(controller.chromeState?.options.filter { $0 == .redactionStyle }.count, 1, "one style pill")
        XCTAssertEqual(controller.toolTip(for: .redaction), "Redaction (P)")
        XCTAssertEqual(controller.toolTip(for: .filledRectangle), "Filled Rectangle (F)")
    }

    func testStyleControlShowsOnlyForRedaction() throws {
        let controller = try makeController()
        func options() -> [ToolOption] { controller.chromeState?.options ?? [] }
        XCTAssertFalse(options().contains(.redactionStyle), "not for Move")
        for tool in EditorTools.all.map(\.tool) where tool != .redaction {
            XCTAssertTrue(controller.perform(EditorCommand.allCases.first { $0.tool == tool }!))
            XCTAssertFalse(options().contains(.redactionStyle), "\(tool)")
        }

        XCTAssertTrue(controller.perform(.toolRedaction))
        XCTAssertEqual(options(), [.redactionStyle, .redactionStrength])
        XCTAssertEqual(controller.shownRedactionStyle, .pixelate)
        controller.chooseRedactionStyle(.blackOut)
        XCTAssertEqual(controller.editor.redactionStyle(), .blackOut)
        XCTAssertEqual(options(), [.redactionStyle], "black out has no strength")
        drag(controller, from: FfiPoint(x: 20, y: 20), to: FfiPoint(x: 80, y: 60))
        XCTAssertEqual(controller.editor.selectedShapeKind(), .blackOut)

        // A selected redaction keeps the control, showing its own style, and
        // a click converts it.
        XCTAssertTrue(controller.perform(.toolMove))
        XCTAssertNotNil(controller.editor.selection())
        XCTAssertTrue(options().contains(.redactionStyle))
        XCTAssertEqual(controller.shownRedactionStyle, .blackOut)
        controller.chooseRedactionStyle(.blur)
        XCTAssertEqual(controller.editor.selectedShapeKind(), .blur)
        XCTAssertTrue(controller.editor.undo() == .changed)
        controller.canvasDidChange(controller.canvas)
        XCTAssertEqual(controller.editor.selectedShapeKind(), .blackOut, "the conversion is one undo step")

        _ = controller.editor.clearSelection()
        controller.canvasDidChange(controller.canvas)
        XCTAssertFalse(options().contains(.redactionStyle))

        // A selected filled rectangle shows its colour, not the redaction
        // styles (Filled Rectangle's options are colour only).
        XCTAssertTrue(controller.perform(.toolFilledRectangle))
        drag(controller, from: FfiPoint(x: 100, y: 20), to: FfiPoint(x: 150, y: 60))
        XCTAssertEqual(controller.editor.selectedShapeKind(), .rectangle)
        XCTAssertEqual(options(), [.color])
    }

    func testThePillsAreThoseOfADrawingThatWasPickedUp() throws {
        let controller = try makeController()
        XCTAssertTrue(controller.perform(.toolArrow))
        drag(controller, from: FfiPoint(x: 20, y: 50), to: FfiPoint(x: 180, y: 50))
        XCTAssertTrue(controller.perform(.toolRectangle))
        XCTAssertEqual(controller.chromeState?.options, [.color, .strokeWidth])
        drag(controller, from: FfiPoint(x: 100, y: 50), to: FfiPoint(x: 100, y: 50))
        XCTAssertEqual(controller.editor.tool(), .rectangle, "the tool stays")
        XCTAssertEqual(controller.chromeState?.options, [.color, .strokeWidth, .arrowStyle])
    }

    func testEqualsAndMinusStepTheSize() throws {
        let controller = try makeController()
        XCTAssertEqual(controller.editor.style().strokeWidth, 7)
        XCTAssertTrue(controller.handleShortcut(keyEvent("=")))
        XCTAssertEqual(controller.editor.style().strokeWidth, 10)
        for _ in 0..<3 { XCTAssertTrue(controller.handleShortcut(keyEvent("="))) }
        XCTAssertEqual(controller.editor.style().strokeWidth, 25, "clamps at the widest")
        for _ in 0..<6 { XCTAssertTrue(controller.handleShortcut(keyEvent("-"))) }
        XCTAssertEqual(controller.editor.style().strokeWidth, 1, "clamps at the thinnest")

        // With an annotation selected, the keys resize it too, undoably.
        XCTAssertTrue(controller.perform(.toolArrow))
        drag(controller, from: FfiPoint(x: 20, y: 20), to: FfiPoint(x: 120, y: 80))
        XCTAssertNotNil(controller.editor.selection())
        func arrowStroke() throws -> Double? {
            let doc = try JSONSerialization.jsonObject(with: Data(controller.editor.documentJson().utf8)) as? [String: Any]
            let annotation = (doc?["annotations"] as? [[String: Any]])?.first
            return (annotation?["style"] as? [String: Any])?["stroke_width"] as? Double
        }
        XCTAssertEqual(try arrowStroke(), 1)
        XCTAssertTrue(controller.handleShortcut(keyEvent("=")))
        XCTAssertEqual(try arrowStroke(), 3, "the selected arrow grew")
        XCTAssertEqual(controller.editor.undo(), .changed)
        XCTAssertEqual(try arrowStroke(), 1, "one undo step")
    }

    func testEveryToolSymbolResolves() {
        for info in EditorTools.all {
            XCTAssertNotNil(Icon.image(info.role, info.name), "\(info.name): \(info.role)")
        }
        for info in EditorTools.redactionStyles {
            XCTAssertNotNil(Icon.image(info.role, info.name), info.name)
        }
        XCTAssertNotNil(Icon.image("eye.slash", "Redaction"))
        XCTAssertNotNil(Icon.image("rectangle.fill", "Filled Rectangle"))
    }
}
