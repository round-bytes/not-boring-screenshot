import AppKit
import XCTest
@testable import NotBoringScreenshot

/// An editor host that counts what the editor tells it about the Dock icon.
@MainActor
final class CountingEditorHost: EditorHost {
    private(set) var opened = 0
    private(set) var closed = 0
    var isCloudAvailable: Bool { false }
    func regularWindowDidOpen() { opened += 1 }
    func regularWindowDidClose() { closed += 1 }
    func editorDidFlatten(_ capture: Capture) {}
    func editorCopy(_ capture: Capture) {}
    func editorSave(_ capture: Capture, askingWhere: Bool) -> Capture? { nil }
    func editorUpload(_ capture: Capture) {}
    func editorPin(_ capture: Capture) {}
    func editorDragCopy(_ capture: Capture) -> URL? { nil }
    func editorDragEnded(_ capture: Capture, succeeded: Bool) {}
    func showError(_ message: String) {}
}

/// Settings › Annotate reaching the editor: drawing options, colour names,
/// always on top and the Dock icon.
@MainActor
final class AnnotateSettingsTests: XCTestCase {
    private var folder: URL!
    private var suiteName: String!
    private var settings: AppSettings!
    private let none = Modifiers(shift: false, option: false, command: false)
    private let screens = [NSRect(x: 0, y: 0, width: 2560, height: 1415)]

    override func setUp() async throws {
        folder = try makeTempFolder("AnnotateSettingsTests")
        suiteName = "AnnotateSettingsTests.\(UUID().uuidString)"
        settings = AppSettings(defaults: UserDefaults(suiteName: suiteName)!)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
        UserDefaults().removePersistentDomain(forName: suiteName)
    }

    private func makeEditor(host: EditorHost? = nil) throws -> EditorWindowController {
        let file = folder.appendingPathComponent("\(UUID().uuidString).png")
        try ImageFileWriter.writePNG(makeTestImage(width: 200, height: 100), scale: 1, to: file)
        let capture = Capture(id: UUID(), fileURL: file, pixelSize: CGSize(width: 200, height: 100), scale: 1, kind: .area,
                              screenRect: nil, displayID: CGMainDisplayID(), createdAt: Date(), savedURL: nil)
        let controller = try EditorWindowController(capture: capture, registry: EditorRegistry(), host: host,
                                                    settings: settings, screens: screens)
        addTeardownBlock { controller.close() }
        return controller
    }

    private func draw(_ tool: Tool, _ points: [FfiPoint], in editor: Editor) {
        _ = editor.setTool(tool: tool)
        _ = editor.pointerDown(p: points[0], m: none, zoom: 1, clickCount: 1)
        for p in points.dropFirst().dropLast() { _ = editor.pointerDrag(p: p, m: none, zoom: 1) }
        _ = editor.pointerUp(p: points[points.count - 1], m: none, zoom: 1)
        _ = editor.clearSelection()
    }

    /// The overlay as the canvas would draw it, whole image at 100%.
    private func overlay(_ editor: Editor) throws -> Data {
        var buf = Data(count: 200 * 100 * 4)
        try editor.renderOverlay(viewport: FfiViewport(source: FfiRect(x: 0, y: 0, w: 200, h: 100), outWidth: 200, outHeight: 100),
                                 out: &buf)
        return buf
    }

    private func coveredPixels(_ buf: Data) -> Int {
        stride(from: 3, to: buf.count, by: 4).filter { buf[$0] > 0 }.count
    }

    private func arrowEnds(_ editor: Editor) throws -> (from: [String: Double], to: [String: Double]) {
        let doc = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(editor.documentJson().utf8)) as? [String: Any])
        let arrow = try XCTUnwrap((doc["annotations"] as? [[String: Any]])?.last?["shape"] as? [String: Any])
        return (try XCTUnwrap(arrow["from"] as? [String: Double]), try XCTUnwrap(arrow["to"] as? [String: Double]))
    }

    func testEditorAppliesRenderOptionsFromSettings() throws {
        let plain = try makeEditor()
        draw(.rectangle, [FfiPoint(x: 40, y: 30), FfiPoint(x: 120, y: 70)], in: plain.editor)
        let withShadow = coveredPixels(try overlay(plain.editor))

        settings.shadowOnObjects = false
        settings.smoothDrawing = false
        settings.inverseArrowDirection = true
        let configured = try makeEditor()
        draw(.rectangle, [FfiPoint(x: 40, y: 30), FfiPoint(x: 120, y: 70)], in: configured.editor)
        XCTAssertLessThan(coveredPixels(try overlay(configured.editor)), withShadow, "no shadow round the rectangle")

        draw(.arrow, [FfiPoint(x: 10, y: 10), FfiPoint(x: 60, y: 40)], in: configured.editor)
        let ends = try arrowEnds(configured.editor)
        XCTAssertEqual(ends.from, ["x": 60, "y": 40], "the head is at the start of the drag")
        XCTAssertEqual(ends.to, ["x": 10, "y": 10])
    }

    func testChangingASettingUpdatesAnOpenEditor() throws {
        let controller = try makeEditor()
        let editor = controller.editor
        draw(.rectangle, [FfiPoint(x: 40, y: 30), FfiPoint(x: 120, y: 70)], in: editor)
        let before = coveredPixels(try overlay(editor))
        settings.shadowOnObjects = false
        XCTAssertLessThan(coveredPixels(try overlay(editor)), before, "the shadow goes at once")
        settings.shadowOnObjects = true
        XCTAssertEqual(coveredPixels(try overlay(editor)), before, "and comes back")

        // Smooth drawing: the same zigzag draws differently.
        let zigzag = [FfiPoint(x: 20, y: 80), FfiPoint(x: 60, y: 20), FfiPoint(x: 100, y: 80), FfiPoint(x: 140, y: 20)]
        draw(.pencil, zigzag, in: editor)
        let smooth = try overlay(editor)
        settings.smoothDrawing = false
        XCTAssertNotEqual(try overlay(editor), smooth, "straight segments instead of a curve")

        settings.inverseArrowDirection = true
        draw(.arrow, [FfiPoint(x: 10, y: 10), FfiPoint(x: 60, y: 40)], in: editor)
        XCTAssertEqual(try arrowEnds(editor).from, ["x": 60, "y": 40])
        settings.inverseArrowDirection = false
        // On an empty place: a drag from the arrow would move it.
        draw(.arrow, [FfiPoint(x: 150, y: 90), FfiPoint(x: 180, y: 60)], in: editor)
        XCTAssertEqual(try arrowEnds(editor).from, ["x": 150, "y": 90])
    }

    func testAutoExpandSettingReachesTheEditor() throws {
        let controller = try makeEditor()
        XCTAssertFalse(settings.canvasAutoExpand, "off by default")
        XCTAssertFalse(controller.editor.autoExpand())
        draw(.arrow, [FfiPoint(x: 150, y: 50), FfiPoint(x: 260, y: 50)], in: controller.editor)
        XCTAssertNil(controller.editor.stage().canvas, "off: the canvas stays")
        settings.canvasAutoExpand = true
        XCTAssertTrue(controller.editor.autoExpand())
        draw(.arrow, [FfiPoint(x: 150, y: 80), FfiPoint(x: 260, y: 80)], in: controller.editor)
        let canvas = try XCTUnwrap(controller.editor.stage().canvas)
        XCTAssertGreaterThanOrEqual(canvas.x + canvas.w, 260, "on: the canvas grows to hold the arrow")
    }

    func testAlwaysOnTopSetsTheWindowLevel() throws {
        let controller = try makeEditor()
        XCTAssertEqual(controller.window?.level, .normal)
        settings.editorAlwaysOnTop = true
        XCTAssertEqual(controller.window?.level, .floating)
        XCTAssertEqual(try makeEditor().window?.level, .floating, "a new editor opens on top")
        settings.editorAlwaysOnTop = false
        XCTAssertEqual(controller.window?.level, .normal)
    }

    func testDockIconSettingControlsTheActivationPolicy() throws {
        settings.editorShowsDockIcon = false
        let host = CountingEditorHost()
        let hidden = try makeEditor(host: host)
        hidden.show()
        XCTAssertEqual(host.opened, 0, "off: opening an editor does not ask for the Dock icon")
        hidden.close()
        XCTAssertEqual(host.closed, 0)

        settings.editorShowsDockIcon = true
        let shown = try makeEditor(host: host)
        shown.show()
        XCTAssertEqual(host.opened, 1)
        settings.editorShowsDockIcon = false
        XCTAssertEqual(host.closed, 1, "turned off while open: the icon goes at once")
        settings.editorShowsDockIcon = true
        XCTAssertEqual(host.opened, 2)
        shown.close()
        XCTAssertEqual(host.closed, 2, "every open is matched by one close")
    }

    func testColorNameLabelFollowsTheSetting() throws {
        let controller = try makeEditor()
        XCTAssertTrue(controller.colorNameLabel.isHidden, "off by default")
        XCTAssertEqual(controller.colorNameLabel.stringValue, "Red")
        settings.showColorNames = true
        XCTAssertFalse(controller.colorNameLabel.isHidden)

        var style = controller.editor.style()
        style.color = FfiColor(r: 0x00, g: 0x7A, b: 0xFF, a: 255)
        _ = controller.editor.setStyle(style: style)
        controller.canvasDidChange(controller.canvas)
        XCTAssertEqual(controller.colorNameLabel.stringValue, "Blue")
        style.color = FfiColor(r: 0x12, g: 0x34, b: 0x56, a: 255)
        _ = controller.editor.setStyle(style: style)
        controller.canvasDidChange(controller.canvas)
        XCTAssertEqual(controller.colorNameLabel.stringValue, "#123456", "a colour from the well by its code")

        settings.showColorNames = false
        XCTAssertTrue(controller.colorNameLabel.isHidden)
    }
}
