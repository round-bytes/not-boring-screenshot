import XCTest
@testable import NotBoringScreenshot

/// The canvas as the system drives it: nothing here calls `updateLayer`
/// by hand, so a canvas the system never lays out fails.
@MainActor
final class CanvasOnScreenTests: XCTestCase {
    private func twoTone(width: Int = 200, height: Int = 100) -> ImageCodec.Decoded {
        var rgba = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let i = (y * width + x) * 4
                rgba[i] = y < height / 2 ? 255 : 0
                rgba[i + 1] = 0
                rgba[i + 2] = y < height / 2 ? 0 : 255
            }
        }
        return ImageCodec.Decoded(rgba: Data(rgba), width: width, height: height, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!, scale: 1)
    }

    /// A window that is on screen for the window server but shows nothing
    /// and takes no clicks, so layers are displayed without anyone seeing it.
    private func invisibleWindow(content: NSView, size: NSSize) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.contentView = content
        window.orderFrontRegardless()
        return window
    }

    func testSystemLaysOutTheImageWithoutAnyManualUpdate() throws {
        let decoded = twoTone()
        let editor = try Editor(baseRgba: decoded.rgba, width: 200, height: 100, scale: 1)
        let canvas = CanvasView(editor: editor, decoded: decoded)
        canvas.frame = NSRect(x: 0, y: 0, width: 248, height: 148)
        let window = invisibleWindow(content: canvas, size: canvas.frame.size)
        defer { window.orderOut(nil) }
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))

        let layers = try XCTUnwrap(canvas.layer?.sublayers)
        let withImage = layers.filter { $0.contents != nil && !$0.frame.isEmpty }
        XCTAssertFalse(withImage.isEmpty, "the capture is on a layer with a real frame")
        XCTAssertTrue(layers.contains { $0.frame == CGRect(x: 24, y: 24, width: 200, height: 100) },
                      "the image sits where the viewport puts it, frames: \(layers.map(\.frame))")
    }

    func testAnAnnotationAppearsAfterTheSystemsOwnRefresh() throws {
        let decoded = twoTone()
        let editor = try Editor(baseRgba: decoded.rgba, width: 200, height: 100, scale: 1)
        let canvas = CanvasView(editor: editor, decoded: decoded)
        canvas.frame = NSRect(x: 0, y: 0, width: 248, height: 148)
        let window = invisibleWindow(content: canvas, size: canvas.frame.size)
        defer { window.orderOut(nil) }
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))

        let none = Modifiers(shift: false, option: false, command: false)
        _ = editor.setTool(tool: .rectangle)
        _ = editor.pointerDown(p: FfiPoint(x: 20, y: 20), m: none, zoom: 1, clickCount: 1)
        _ = editor.pointerDrag(p: FfiPoint(x: 120, y: 80), m: none, zoom: 1)
        canvas.handle(editor.pointerUp(p: FfiPoint(x: 120, y: 80), m: none, zoom: 1))
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))

        // The overlay is the top layer; it has pixels once the system refreshed it.
        let overlay = try XCTUnwrap(canvas.layer?.sublayers?.last)
        XCTAssertNotNil(overlay.contents)
        XCTAssertFalse(overlay.frame.isEmpty)
    }

    /// The overlay layer's pixel at a point of the canvas.
    private func overlayPixel(_ canvas: CanvasView, at p: CGPoint) throws -> [UInt8] {
        let layer = try XCTUnwrap(canvas.layer?.sublayers?.last)
        let image = try XCTUnwrap(layer.contents) as! CGImage
        guard layer.frame.contains(p) else { return [0, 0, 0, 0] }
        let x = Int((p.x - layer.frame.minX) / layer.frame.width * CGFloat(image.width))
        let y = Int((p.y - layer.frame.minY) / layer.frame.height * CGFloat(image.height))
        let context = try XCTUnwrap(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                              space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let pixel = try XCTUnwrap(image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)))
        context.draw(pixel, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return Array(UnsafeBufferPointer(start: context.data!.assumingMemoryBound(to: UInt8.self), count: 4))
    }

    /// An object in the canvas's corner: the part of its handle past the
    /// canvas is on screen at every zoom, and nothing else is out there.
    func testAHandleOnTheCanvasEdgeIsWholeAtEveryZoom() throws {
        let decoded = twoTone()
        let editor = try Editor(baseRgba: decoded.rgba, width: 200, height: 100, scale: 1)
        let canvas = CanvasView(editor: editor, decoded: decoded)
        canvas.frame = NSRect(x: 0, y: 0, width: 900, height: 500)
        let window = invisibleWindow(content: canvas, size: canvas.frame.size)
        defer { window.orderOut(nil) }

        let none = Modifiers(shift: false, option: false, command: false)
        _ = editor.setTool(tool: .rectangle)
        _ = editor.pointerDown(p: FfiPoint(x: 120, y: 60), m: none, zoom: 1, clickCount: 1)
        canvas.handle(editor.pointerUp(p: FfiPoint(x: 200, y: 0), m: none, zoom: 1))
        _ = editor.setTool(tool: .select)
        for percent in [50, 100, 137, 200] {
            canvas.zoom(toPercent: percent)
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
            let vm = try XCTUnwrap(canvas.viewport)
            let corner = vm.viewRect(fromImage: CGRect(x: 200, y: 0, width: 0, height: 0)).origin
            for offset in [CGSize(width: 2, height: -2), CGSize(width: -2, height: -2), CGSize(width: 2, height: 2)] {
                let p = try overlayPixel(canvas, at: CGPoint(x: corner.x + offset.width, y: corner.y + offset.height))
                XCTAssertGreaterThan(p[2], 200, "\(percent)%, \(offset): the handle's blue, got \(p)")
                XCTAssertEqual(p[3], 255, "\(percent)%, \(offset)")
            }
            XCTAssertEqual(try overlayPixel(canvas, at: CGPoint(x: corner.x + 14, y: corner.y - 14)), [0, 0, 0, 0])
            XCTAssertTrue(canvas.bounds.contains(try XCTUnwrap(canvas.layer?.sublayers?.last).frame), "never over the bars")
            // Grabbed just outside the canvas, the handle resizes.
            XCTAssertEqual(editor.cursorAt(p: FfiPoint(x: 200 + 3 / Float(vm.zoom), y: -3 / Float(vm.zoom)), zoom: Float(vm.zoom)),
                           .resizeNesw)
        }
        // Dragged from there through the view.
        canvas.zoomToActualSize()
        let vm = try XCTUnwrap(canvas.viewport)
        func event(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat) throws -> NSEvent {
            let view = vm.viewRect(fromImage: CGRect(x: x, y: y, width: 0, height: 0)).origin
            return try XCTUnwrap(NSEvent.mouseEvent(with: type, location: canvas.convert(view, to: nil), modifierFlags: [], timestamp: 0,
                                                    windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                                                    pressure: 1))
        }
        canvas.mouseDown(with: try event(.leftMouseDown, 203, -3))
        canvas.mouseDragged(with: try event(.leftMouseDragged, 183, 17))
        canvas.mouseUp(with: try event(.leftMouseUp, 183, 17))
        XCTAssertEqual(editor.cursorAt(p: FfiPoint(x: 180, y: 20), zoom: 1), .resizeNesw, "the corner moved with the drag")
    }

    /// With nothing selected the overlay covers the canvas alone.
    func testWithoutASelectionTheOverlayStopsAtTheCanvas() throws {
        let decoded = twoTone()
        let editor = try Editor(baseRgba: decoded.rgba, width: 200, height: 100, scale: 1)
        let canvas = CanvasView(editor: editor, decoded: decoded)
        canvas.frame = NSRect(x: 0, y: 0, width: 248, height: 148)
        canvas.updateLayer()
        XCTAssertEqual(canvas.layer?.sublayers?.last?.frame, CGRect(x: 24, y: 24, width: 200, height: 100))
    }

    /// With a background the base layer shows the core's stage over the
    /// whole frame, laid out and drawn by the system.
    func testTheStageIsShownAfterTheSystemsOwnRefresh() throws {
        let decoded = twoTone()
        let editor = try Editor(baseRgba: decoded.rgba, width: 200, height: 100, scale: 1)
        var background = defaultBackground()
        background.padding = 20
        _ = editor.setBackground(background: background)
        let canvas = CanvasView(editor: editor, decoded: decoded)
        canvas.frame = NSRect(x: 0, y: 0, width: 400, height: 300)
        let window = invisibleWindow(content: canvas, size: canvas.frame.size)
        defer { window.orderOut(nil) }
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))

        let frame = editor.frameRect()
        XCTAssertLessThan(frame.x, 0)
        XCTAssertFalse(canvas.showsCaptureImage)
        let vm = try XCTUnwrap(canvas.viewport)
        let expected = vm.viewRect(fromImage: CGRect(x: CGFloat(frame.x), y: CGFloat(frame.y), width: CGFloat(frame.w),
                                                     height: CGFloat(frame.h)))
        let layers = try XCTUnwrap(canvas.layer?.sublayers)
        XCTAssertTrue(layers.contains { $0.contents != nil && $0.frame == expected },
                      "the stage covers the frame \(expected), frames: \(layers.map(\.frame))")
    }

    /// The whole editor on a capture file, as opening it from a thumbnail does.
    func testEditorWindowShowsItsCapture() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("nbs-canvas-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let decoded = twoTone(width: 610, height: 326)
        let image = try XCTUnwrap(ImageCodec.makeImage(rgba: decoded.rgba, width: 610, height: 326, colorSpace: decoded.colorSpace))
        let url = dir.appendingPathComponent("capture.png")
        try ImageFileWriter.writePNG(image, scale: 1, to: url)
        let capture = Capture(id: UUID(), fileURL: url, pixelSize: CGSize(width: 610, height: 326), scale: 1, kind: .area,
                              screenRect: nil, displayID: CGMainDisplayID(), createdAt: Date(), savedURL: nil)

        let controller = try EditorWindowController(capture: capture, registry: EditorRegistry(), host: nil)
        let window = try XCTUnwrap(controller.window)
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.orderFrontRegardless()
        defer { controller.close() }
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))

        func canvas(in view: NSView) -> CanvasView? {
            (view as? CanvasView) ?? view.subviews.lazy.compactMap { canvas(in: $0) }.first
        }
        let found = try XCTUnwrap(window.contentView.flatMap { canvas(in: $0) })
        let shown = (found.layer?.sublayers ?? []).filter { $0.contents != nil && !$0.frame.isEmpty }
        XCTAssertFalse(shown.isEmpty, "the editor shows the capture")
        XCTAssertEqual(shown.first?.frame.size, CGSize(width: 610, height: 326), "at 100%: the capture fits the window")
    }
}
