import XCTest
@testable import NotBoringScreenshot

final class EditorExportTests: XCTestCase {
    private var folder: URL!
    private let none = Modifiers(shift: false, option: false, command: false)

    override func setUpWithError() throws {
        folder = try makeTempFolder("export")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    /// A 400x300 opaque Display P3 image at 144 dpi, decoded.
    private func decodedP3() throws -> ImageCodec.Decoded {
        let space = CGColorSpace(name: CGColorSpace.displayP3)!
        let ctx = CGContext(data: nil, width: 400, height: 300, bitsPerComponent: 8, bytesPerRow: 0,
                            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        for i in 0..<20 {
            ctx.setFillColor(CGColor(colorSpace: space, components: [CGFloat(i) / 20, 0.3, 1 - CGFloat(i) / 20, 1])!)
            ctx.fill(CGRect(x: i * 20, y: 0, width: 20, height: 300))
        }
        let url = folder.appendingPathComponent("base.png")
        try ImageFileWriter.writePNG(ctx.makeImage()!, scale: 2, to: url)
        return try ImageCodec.decode(url: url)
    }

    private func editor(for decoded: ImageCodec.Decoded) throws -> Editor {
        try Editor(baseRgba: decoded.rgba, width: UInt32(decoded.width), height: UInt32(decoded.height), scale: Float(decoded.scale))
    }

    func testFlattenWritesAFileOfFinalSizeInTheOriginalColourSpace() throws {
        let decoded = try decodedP3()
        let editor = try editor(for: decoded)
        _ = editor.setTool(tool: .crop)
        _ = editor.pointerDown(p: FfiPoint(x: 10, y: 10), m: none, zoom: 1, clickCount: 1)
        _ = editor.pointerUp(p: FfiPoint(x: 110, y: 60), m: none, zoom: 1)
        XCTAssertEqual(editor.applyCrop(), .changed)
        let url = folder.appendingPathComponent("out.png")
        try EditorExport.flatten(editor: editor, decoded: decoded, to: url)
        let out = try ImageCodec.decode(url: url)
        XCTAssertEqual(out.width, 100)
        XCTAssertEqual(out.height, 50)
        XCTAssertEqual(out.colorSpace.name, CGColorSpace.displayP3)
        XCTAssertEqual(out.scale, 2)
    }

    /// A turn, a smaller image size or a background alone, with no
    /// annotation and no crop, still changes the file written.
    func testFlattenWritesTheStageWithNothingElseChanged() throws {
        let cases: [(String, (Editor) -> Void, (Int, Int))] = [
            ("turned", { _ = $0.rotateLeft() }, (300, 400)),
            ("half size", { _ = $0.setOutputScale(scale: 0.5) }, (200, 150)),
            ("background", { _ = $0.setBackground(background: defaultBackground()) }, (0, 0)),
        ]
        for (name, change, expected) in cases {
            let decoded = try decodedP3()
            let editor = try editor(for: decoded)
            change(editor)
            let size = editor.finalSize()
            if expected != (0, 0) {
                XCTAssertEqual(Int(size.width), expected.0, name)
                XCTAssertEqual(Int(size.height), expected.1, name)
            } else {
                XCTAssertGreaterThan(size.width, 400, name)
            }
            let url = folder.appendingPathComponent("\(name).png")
            try EditorExport.flatten(editor: editor, decoded: decoded, to: url)
            let out = try ImageCodec.decode(url: url)
            XCTAssertEqual(out.width, Int(size.width), name)
            XCTAssertEqual(out.height, Int(size.height), name)
            XCTAssertNotEqual(out.rgba, decoded.rgba, name)
        }
    }

    func testFlattenWithNoAnnotationsLeavesPixelsIdentical() throws {
        let decoded = try decodedP3()
        let url = folder.appendingPathComponent("out.png")
        try EditorExport.flatten(editor: try editor(for: decoded), decoded: decoded, to: url)
        let out = try ImageCodec.decode(url: url)
        XCTAssertEqual(out.rgba, decoded.rgba)
    }

    func testFlattenReplacesAnExistingFile() throws {
        let decoded = try decodedP3()
        let url = folder.appendingPathComponent("out.png")
        try Data("old".utf8).write(to: url)
        try EditorExport.flatten(editor: try editor(for: decoded), decoded: decoded, to: url)
        XCTAssertEqual(try ImageCodec.decode(url: url).width, 400)
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0 != "out.png" && $0 != "base.png" }
        XCTAssertEqual(leftovers, [])
    }

    /// The document (and its pixelate seeds) never travels with the image.
    func testFlattenedFileCarriesNoDocumentMetadata() throws {
        let decoded = try decodedP3()
        let editor = try editor(for: decoded)
        _ = editor.setTool(tool: .redaction)   // Pixelate is the default style
        _ = editor.pointerDown(p: FfiPoint(x: 10, y: 10), m: none, zoom: 1, clickCount: 1)
        _ = editor.pointerUp(p: FfiPoint(x: 110, y: 60), m: none, zoom: 1)
        let url = folder.appendingPathComponent("out.png")
        try EditorExport.flatten(editor: editor, decoded: decoded, to: url)
        let bytes = try Data(contentsOf: url)
        for chunk in ["tEXt", "iTXt", "zTXt"] {
            XCTAssertNil(bytes.range(of: Data(chunk.utf8)), "no \(chunk) chunk")
        }
        XCTAssertNil(bytes.range(of: Data("seed".utf8)))
        XCTAssertNil(bytes.range(of: Data("pixelate".utf8)))
    }

    func testPresetPaletteHasTenDistinctColours() {
        XCTAssertEqual(EditorPalette.presets.count, 10)
        XCTAssertEqual(Set(EditorPalette.presets.map(\.hex)).count, 10)
        XCTAssertTrue(EditorPalette.presets.contains { $0.ffi == FfiColor(r: 0xF2, g: 0x3D, b: 0x3D, a: 255) },
                      "the default annotation colour is a preset")
    }
}

final class EditorToolsTests: XCTestCase {
    func testEveryToolHasAKeyAndAGlyph() {
        XCTAssertEqual(EditorTools.strip.count, 12)
        XCTAssertEqual(Set(EditorTools.strip.map(\.tool)).count, 12)
        XCTAssertFalse(EditorTools.strip.contains { $0.tool == .crop }, "Crop is a panel button, not in the strip")
        for info in EditorTools.all {
            XCTAssertNotNil(Icon.image(info.role, info.name), info.name)
            // Keys are the editor shortcuts now (Settings → Shortcuts): the
            // tooltip's key is the command's, and that command picks the tool.
            XCTAssertEqual(info.command.tool, info.tool, "the tooltip key of \(info.name) selects \(info.name)")
            XCTAssertNotNil(info.command.defaultShortcut, "\(info.name) has a key")
        }
        for info in EditorTools.redactionStyles {
            XCTAssertNotNil(Icon.image(info.symbol, info.name), info.symbol)
        }
        for symbol in EditorTools.otherSymbols {
            XCTAssertNotNil(NSImage(systemSymbolName: symbol, accessibilityDescription: nil), symbol)
        }
    }

    func testBoxedTextContrastFollowsTheCoreRule() {
        XCTAssertEqual(TextEditingController.contrasting(FfiColor(r: 0x1A, g: 0x1A, b: 0x1A, a: 255)), .white)
        XCTAssertEqual(TextEditingController.contrasting(FfiColor(r: 255, g: 255, b: 255, a: 255)), .black)
        XCTAssertEqual(TextEditingController.contrasting(FfiColor(r: 0xFF, g: 0xD2, b: 0x1F, a: 255)), .black)
    }
}
