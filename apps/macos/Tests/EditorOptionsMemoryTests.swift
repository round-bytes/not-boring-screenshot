import AppKit
import XCTest
@testable import NotBoringScreenshot

/// Tool options remembered per tool in a window and across launches, and the
/// strip's tooltips following the shortcut store.
@MainActor
final class EditorOptionsMemoryTests: XCTestCase {
    private var folder: URL!
    private var suiteName: String!
    private var defaults: UserDefaults!
    private let none = Modifiers(shift: false, option: false, command: false)
    private let screens = [NSRect(x: 0, y: 0, width: 2560, height: 1415)]
    private let red = EditorPalette.presets[1].ffi
    private let green = EditorPalette.presets[4].ffi
    private let blue = EditorPalette.presets[6].ffi
    private let pink = EditorPalette.presets[8].ffi

    override func setUp() async throws {
        folder = try makeTempFolder("EditorOptionsMemoryTests")
        suiteName = "EditorOptionsMemoryTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)!
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
        UserDefaults().removePersistentDomain(forName: suiteName)
    }

    private func makeEditor(settings: AppSettings? = nil, shortcuts: LocalShortcutStore? = nil) throws -> EditorWindowController {
        let file = folder.appendingPathComponent("\(UUID().uuidString).png")
        try ImageFileWriter.writePNG(makeTestImage(width: 200, height: 100), scale: 1, to: file)
        let capture = Capture(id: UUID(), fileURL: file, pixelSize: CGSize(width: 200, height: 100), scale: 1, kind: .area,
                              screenRect: nil, displayID: CGMainDisplayID(), createdAt: Date(), savedURL: nil)
        let controller = try EditorWindowController(capture: capture, registry: EditorRegistry(), host: nil,
                                                    shortcuts: shortcuts, settings: settings, screens: screens)
        addTeardownBlock { controller.close() }
        return controller
    }

    private func drag(_ editor: Editor, from: FfiPoint, to: FfiPoint) {
        _ = editor.pointerDown(p: from, m: none, zoom: 1, clickCount: 1)
        _ = editor.pointerDrag(p: to, m: none, zoom: 1)
        _ = editor.pointerUp(p: to, m: none, zoom: 1)
    }

    /// The colour of the document's annotation at `index`, as stored.
    private func annotationColor(_ editor: Editor, at index: Int) throws -> [String: Int] {
        let doc = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(editor.documentJson().utf8)) as? [String: Any])
        let annotations = try XCTUnwrap(doc["annotations"] as? [[String: Any]])
        let style = try XCTUnwrap(annotations[index]["style"] as? [String: Any])
        return try XCTUnwrap(style["color"] as? [String: Int])
    }

    func testEachToolRemembersItsOptionsInTheSession() throws {
        let c = try makeEditor()
        XCTAssertTrue(c.perform(.toolArrow))
        c.topBarChanged(.color(blue))
        c.topBarChanged(.strokeWidth(10))
        c.topBarChanged(.arrowStyle(.double))
        XCTAssertTrue(c.perform(.toolRectangle))
        c.topBarChanged(.color(green))
        c.topBarChanged(.strokeWidth(3))

        c.topBarChoseTool(.arrow)
        var style = c.editor.style()
        XCTAssertEqual(style.color, blue, "Arrow comes back with its own colour")
        XCTAssertEqual(style.strokeWidth, 10)
        XCTAssertEqual(style.arrowStyle, .double)
        XCTAssertEqual(c.chromeState?.style.color, blue, "and the bar shows it")
        XCTAssertTrue(c.perform(.toolRectangle))
        style = c.editor.style()
        XCTAssertEqual(style.color, green)
        XCTAssertEqual(style.strokeWidth, 3)

        // A tool not used yet in this window starts from the last options used.
        XCTAssertTrue(c.perform(.toolLine))
        XCTAssertEqual(c.editor.style().color, green)
        XCTAssertEqual(c.editor.style().strokeWidth, 3)

        // Text keeps its size; the counter its numbering.
        XCTAssertTrue(c.perform(.toolText))
        c.topBarChanged(.fontSize(36))
        c.topBarChanged(.color(red))
        XCTAssertTrue(c.perform(.toolCounter))
        c.topBarChanged(.counterStyle(.roman))
        XCTAssertTrue(c.perform(.toolText))
        XCTAssertEqual(c.editor.style().fontSize, 36)
        XCTAssertEqual(c.editor.style().color, red)
        XCTAssertTrue(c.perform(.toolCounter))
        XCTAssertEqual(c.editor.style().counterStyle, .roman)

        // The size keys count as a change of the tool's options.
        XCTAssertTrue(c.perform(.toolArrow))
        XCTAssertEqual(c.editor.style().color, blue)
        XCTAssertTrue(c.perform(.increaseToolSize))
        XCTAssertEqual(c.editor.style().strokeWidth, 15)
        XCTAssertTrue(c.perform(.toolRectangle))
        XCTAssertTrue(c.perform(.toolArrow))
        XCTAssertEqual(c.editor.style().strokeWidth, 15)

        // Choosing another tool lets go of the selection rather than
        // restyling it with the new tool's options.
        drag(c.editor, from: FfiPoint(x: 20, y: 20), to: FfiPoint(x: 120, y: 80))
        XCTAssertNotNil(c.editor.selection(), "the new arrow is selected")
        XCTAssertTrue(c.perform(.toolRectangle))
        XCTAssertNil(c.editor.selection())
        XCTAssertEqual(try annotationColor(c.editor, at: 0), ["r": 0x00, "g": 0x7A, "b": 0xFF, "a": 255], "the arrow stays blue")

        // Restyling an arrow with Move gives the Arrow tool those options.
        XCTAssertTrue(c.perform(.toolMove))
        _ = c.editor.pointerDown(p: FfiPoint(x: 70, y: 50), m: none, zoom: 1, clickCount: 1)
        _ = c.editor.pointerUp(p: FfiPoint(x: 70, y: 50), m: none, zoom: 1)
        XCTAssertEqual(c.editor.selectionTool(), .arrow)
        c.topBarChanged(.color(pink))
        XCTAssertTrue(c.perform(.toolMove), "Move keeps the selection")
        XCTAssertNotNil(c.editor.selection())
        XCTAssertTrue(c.perform(.toolArrow))
        XCTAssertEqual(c.editor.style().color, pink)
        XCTAssertEqual(c.editor.style().strokeWidth, 15)
    }

    /// Pasting an annotation, or opening a text to edit, shows that
    /// annotation's look; the tool's own options are not replaced by it.
    func testAdoptedLooksDoNotReplaceAToolsOptions() throws {
        let c = try makeEditor()
        let pasteboard = makeTestPasteboard()
        defer { pasteboard.releaseGlobally() }
        c.pasteboard = pasteboard

        // A green rectangle on the pasteboard.
        XCTAssertTrue(c.perform(.toolRectangle))
        c.topBarChanged(.color(green))
        drag(c.editor, from: FfiPoint(x: 20, y: 20), to: FfiPoint(x: 80, y: 60))
        XCTAssertNotNil(c.editor.selection())
        XCTAssertTrue(c.handleShortcut(keyEvent("c", .command)))

        // Arrow is blue; the pasted rectangle is selected and shows green.
        XCTAssertTrue(c.perform(.toolArrow))
        c.topBarChanged(.color(blue))
        c.paste(nil)
        XCTAssertEqual(c.editor.style().color, green, "the pasted rectangle's look shows")
        XCTAssertTrue(c.perform(.toolLine))
        XCTAssertTrue(c.perform(.toolArrow))
        XCTAssertEqual(c.editor.style().color, blue, "Arrow keeps its own colour")

        // Text is red; a pink text opened with the Text tool shows pink.
        XCTAssertTrue(c.perform(.toolText))
        c.topBarChanged(.color(red))
        var pinkStyle = c.editor.style()
        pinkStyle.color = pink
        _ = c.editor.setStyle(style: pinkStyle)
        _ = c.editor.commitText(id: nil, origin: FfiPoint(x: 120, y: 30), text: "Hi")
        XCTAssertTrue(c.perform(.toolText))
        XCTAssertEqual(c.editor.style().color, red)
        c.canvas.handle(c.editor.pointerDown(p: FfiPoint(x: 126, y: 40), m: none, zoom: 1, clickCount: 1))
        XCTAssertNotNil(c.editor.editingText(), "the pink text is open")
        XCTAssertEqual(c.editor.style().color, pink)
        XCTAssertTrue(c.perform(.toolLine))
        XCTAssertTrue(c.perform(.toolText))
        XCTAssertEqual(c.editor.style().color, red, "Text keeps its own colour")
    }

    func testStyleDefaultsPersistAcrossLaunches() throws {
        let first = AppSettings(defaults: defaults)
        XCTAssertNil(first.editorStyleDefaults, "nothing stored on a first launch")
        let a = try makeEditor(settings: first)
        XCTAssertTrue(a.perform(.toolArrow))
        a.topBarChanged(.color(blue))
        a.topBarChanged(.strokeWidth(10))
        a.topBarChanged(.arrowStyle(.straight))
        XCTAssertTrue(a.perform(.toolText))
        a.topBarChanged(.fontSize(36))
        a.topBarChanged(.textStyle(.boxed))
        XCTAssertTrue(a.perform(.toolCounter))
        a.topBarChanged(.counterStyle(.upperLetters))
        a.close()

        // The next launch reads them back.
        let second = AppSettings(defaults: defaults)
        XCTAssertEqual(second.editorStyleDefaults,
                       EditorStyleDefaults(color: blue, strokeWidth: 10, fontSize: 36, arrowStyle: .straight, counterStyle: .upperLetters))
        let b = try makeEditor(settings: second)
        var style = b.editor.style()
        XCTAssertEqual(style.color, blue)
        XCTAssertEqual(style.strokeWidth, 10)
        XCTAssertEqual(style.fontSize, 36)
        XCTAssertEqual(style.arrowStyle, .straight)
        XCTAssertEqual(style.counterStyle, .upperLetters)
        XCTAssertEqual(style.textStyle, .plain, "only the five options are kept")

        // Every tool starts from them in the new window.
        XCTAssertTrue(b.perform(.toolRectangle))
        style = b.editor.style()
        XCTAssertEqual(style.color, blue)
        XCTAssertEqual(style.strokeWidth, 10)

        // Without settings nothing is read or written.
        let plain = try makeEditor()
        XCTAssertEqual(plain.editor.style().color, red, "the editor's own default")
    }

    /// The stored options come from outside the process: every field is
    /// checked, and one that is not valid is left out so the editor's own
    /// default stands.
    func testStoredStyleDefaultsAreValidated() throws {
        func decode(_ json: String) -> EditorStyleDefaults? { EditorStyleDefaults.decode(Data(json.utf8)) }
        let fields = ["color": ##""#007AFFFF""##, "strokeWidth": "10", "fontSize": "36",
                      "arrowStyle": #""straight""#, "counterStyle": #""roman""#]
        func json(_ replacing: [String: String]) -> String {
            "{" + fields.merging(replacing) { $1 }.map { "\"\($0)\":\($1)" }.joined(separator: ",") + "}"
        }
        let good = EditorStyleDefaults(color: blue, strokeWidth: 10, fontSize: 36, arrowStyle: .straight, counterStyle: .roman)
        XCTAssertEqual(decode(json([:])), good)
        XCTAssertEqual(EditorStyleDefaults.decode(good.json), good, "round trip")

        let hostile: [(String, String)] = [
            ("color", ##""#007AFF""##), ("color", ##""#GGGGGGGG""##), ("color", #""red""#), ("color", "123"),
            ("color", ##""#007AFFFF00""##), ("color", #""+007AFFFF""#), ("color", "null"), ("color", "[0,122,255,255]"),
            ("strokeWidth", "-4"), ("strokeWidth", "0"), ("strokeWidth", "0.5"), ("strokeWidth", "26"), ("strokeWidth", "1e308"),
            ("strokeWidth", #""8""#), ("strokeWidth", "true"), ("strokeWidth", "null"),
            ("fontSize", "5000"), ("fontSize", "-1"), ("fontSize", "9"), ("fontSize", "false"), ("fontSize", "{}"),
            ("arrowStyle", #""wavy""#), ("arrowStyle", "3"), ("arrowStyle", #""Straight""#), ("arrowStyle", #""""#),
            ("counterStyle", #""emoji""#), ("counterStyle", "1"), ("counterStyle", "[]"),
        ]
        for (key, value) in hostile {
            let decoded = try XCTUnwrap(decode(json([key: value])), "\(key) = \(value)")
            var expected = good
            switch key {
            case "color": expected.color = nil
            case "strokeWidth": expected.strokeWidth = nil
            case "fontSize": expected.fontSize = nil
            case "arrowStyle": expected.arrowStyle = nil
            default: expected.counterStyle = nil
            }
            XCTAssertEqual(decoded, expected, "\(key) = \(value) is left out, the rest kept")
        }

        // A number too large for a double, not JSON, not an object, too long.
        XCTAssertNil(decode(json(["strokeWidth": "1e400"]))?.strokeWidth)
        XCTAssertNil(decode("not json"))
        XCTAssertNil(decode("[1, 2, 3]"))
        XCTAssertNil(decode(##""#007AFFFF""##))
        XCTAssertNil(decode(json(["padding": "\"" + String(repeating: "x", count: 5000) + "\""])))
        XCTAssertEqual(decode("{}"), EditorStyleDefaults(color: nil, strokeWidth: nil, fontSize: nil, arrowStyle: nil, counterStyle: nil))

        // Stored garbage or hostile values: the editor still opens with
        // valid options.
        defaults.set(Data("garbage".utf8), forKey: "editorStyleDefaults")
        XCTAssertNil(AppSettings(defaults: defaults).editorStyleDefaults)
        defaults.set("a string, not data", forKey: "editorStyleDefaults")
        XCTAssertNil(AppSettings(defaults: defaults).editorStyleDefaults)
        defaults.set(Data(json(["strokeWidth": "-4", "fontSize": "5000", "arrowStyle": #""wavy""#]).utf8),
                     forKey: "editorStyleDefaults")
        let settings = AppSettings(defaults: defaults)
        let c = try makeEditor(settings: settings)
        let style = c.editor.style()
        XCTAssertEqual(style.color, blue, "the valid fields still apply")
        XCTAssertEqual(style.strokeWidth, 7, "the default width")
        XCTAssertEqual(style.fontSize, 30, "the default size")
        XCTAssertEqual(style.arrowStyle, .tapered, "the default arrow")
        XCTAssertEqual(style.counterStyle, .roman)
    }

    func testStripTooltipsFollowTheShortcutStore() throws {
        let shortcuts = LocalShortcutStore(defaults: defaults, isCloudAvailable: false)
        let c = try makeEditor(shortcuts: shortcuts)
        for info in EditorTools.strip + [EditorTools.crop] {
            let key = try XCTUnwrap(shortcuts.shortcut(for: info.command), info.name).displayString
            XCTAssertEqual(c.toolTip(for: info.tool), "\(info.name) (\(key))")
        }
        XCTAssertEqual(c.toolTip(for: .arrow), "Arrow (A)")
        XCTAssertEqual(c.toolTip(for: .spotlight), "Spotlight (H)")
        XCTAssertEqual(c.toolTip(for: .crop), "Crop (K)")

        shortcuts.set(LocalShortcut(key: "w"), for: .toolArrow)
        XCTAssertEqual(c.toolTip(for: .arrow), "Arrow (W)", "a new key shows at once")
        shortcuts.set(nil, for: .toolSpotlight)
        XCTAssertEqual(c.toolTip(for: .spotlight), "Spotlight", "no key, just the name")
        shortcuts.set(LocalShortcut(key: "j"), for: .toolCrop)
        XCTAssertEqual(c.toolTip(for: .crop), "Crop (J)")
        XCTAssertEqual(c.toolTip(for: .rectangle), "Rectangle (R)", "the others are untouched")
    }
}
