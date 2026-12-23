import XCTest
@testable import NotBoringScreenshot

@MainActor
final class CanvasViewTests: XCTestCase {
    /// 200x100 sRGB: red top half, blue bottom half.
    private func decodedTwoTone() -> ImageCodec.Decoded {
        let (w, h) = (200, 100)
        var data = Data(count: w * h * 4)
        for y in 0..<h {
            for x in 0..<w {
                let i = (y * w + x) * 4
                data[i] = y < h / 2 ? 255 : 0
                data[i + 1] = 0
                data[i + 2] = y < h / 2 ? 0 : 255
                data[i + 3] = 255
            }
        }
        return ImageCodec.Decoded(rgba: data, width: w, height: h, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!, scale: 1)
    }

    /// Renders the canvas's layer tree as it would appear, top row first.
    private func snapshot(_ view: CanvasView) -> (pixel: (Int, Int) -> [UInt8], width: Int) {
        view.updateLayer()
        let (w, h) = (Int(view.bounds.width), Int(view.bounds.height))
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        // Core Animation draws in a bottom-left space; flip so row 0 is the top.
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: 1, y: -1)
        view.layer!.render(in: ctx)
        let bytes = Array(UnsafeBufferPointer(start: ctx.data!.assumingMemoryBound(to: UInt8.self), count: w * h * 4))
        let image = ctx.makeImage()!
        if let dir = ProcessInfo.processInfo.environment["NBS_SNAPSHOT_DIR"] {
            let url = URL(fileURLWithPath: dir).appendingPathComponent("canvas.png")
            try? ImageFileWriter.writePNG(image, scale: 1, to: url)
        }
        return ({ x, y in
            // The bitmap's memory is top row first after the flip above.
            let i = (y * w + x) * 4
            return [bytes[i], bytes[i + 1], bytes[i + 2], bytes[i + 3]]
        }, w)
    }

    func testBaseImageIsUprightAndAnnotationsAppearInTheOverlay() throws {
        let decoded = decodedTwoTone()
        let editor = try Editor(baseRgba: decoded.rgba, width: 200, height: 100, scale: 1)
        let view = CanvasView(editor: editor, decoded: decoded)
        view.setFrameSize(NSSize(width: 248, height: 148))   // fits at 100% with 24 pt padding
        XCTAssertEqual(view.viewport?.zoom, 1)
        let none = Modifiers(shift: false, option: false, command: false)
        _ = editor.setTool(tool: .rectangle)
        _ = editor.pointerDown(p: FfiPoint(x: 150, y: 10), m: none, zoom: 1, clickCount: 1)
        _ = editor.pointerUp(p: FfiPoint(x: 190, y: 90), m: none, zoom: 1)
        _ = editor.clearSelection()
        let snap = snapshot(view)
        // Image pixel (x, y) is at view point (24 + x, 24 + y).
        let top = snap.pixel(24 + 20, 24 + 10)
        let bottom = snap.pixel(24 + 20, 24 + 90)
        XCTAssertGreaterThan(top[0], 200, "top of the image is red: \(top)")
        XCTAssertLessThan(top[2], 50, "\(top)")
        XCTAssertGreaterThan(bottom[2], 200, "bottom of the image is blue: \(bottom)")
        // The rectangle's left edge (red stroke over blue) shows on the overlay.
        let edge = snap.pixel(24 + 150, 24 + 75)
        XCTAssertGreaterThan(edge[0], 150, "annotation stroke: \(edge)")
    }

    func testTheBaseLayerIsMaskedUnderRedactions() throws {
        let decoded = decodedTwoTone()
        let editor = try Editor(baseRgba: decoded.rgba, width: 200, height: 100, scale: 1)
        let view = CanvasView(editor: editor, decoded: decoded)
        view.setFrameSize(NSSize(width: 248, height: 148))
        let none = Modifiers(shift: false, option: false, command: false)
        _ = editor.setTool(tool: .redaction)
        _ = editor.pointerDown(p: FfiPoint(x: 20, y: 20), m: none, zoom: 1, clickCount: 1)
        _ = editor.pointerUp(p: FfiPoint(x: 80, y: 60), m: none, zoom: 1)
        view.updateLayer()
        let path = try XCTUnwrap(view.baseMaskPath)
        XCTAssertFalse(path.contains(CGPoint(x: 50, y: 40), using: .evenOdd), "hidden under the pixelate")
        XCTAssertTrue(path.contains(CGPoint(x: 150, y: 40), using: .evenOdd), "shown elsewhere")
    }

    func testToolKeysCoverEveryTool() {
        // Tool keys are editor shortcuts now: one distinct default key per
        // tool command, each picking a different tool. Every tool is
        // reachable.
        let toolCommands = EditorCommand.allCases.filter { $0.tool != nil }
        let keys = toolCommands.compactMap(\.defaultShortcut)
        XCTAssertEqual(keys.count, toolCommands.count)
        XCTAssertEqual(Set(keys).count, keys.count, "no two tools share a key")
        XCTAssertEqual(Set(toolCommands.compactMap(\.tool)), Set(EditorTools.all.map(\.tool)))
    }
}
