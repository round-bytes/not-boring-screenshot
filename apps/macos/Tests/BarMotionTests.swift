import AppKit
import XCTest
@testable import NotBoringScreenshot

/// On screen, the bars' changes of fill and ink fade with the app's motion;
/// the views' own state is the final look at once, so a view drawn straight
/// away never shows a frame of the fade.
@MainActor
final class BarMotionTests: XCTestCase {
    private func makeController() throws -> EditorWindowController {
        let folder = try makeTempFolder("BarMotionTests")
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("capture.png")
        try ImageFileWriter.writePNG(makeTestImage(width: 400, height: 300), scale: 1, to: file)
        let capture = Capture(id: UUID(), fileURL: file, pixelSize: CGSize(width: 400, height: 300), scale: 1, kind: .area,
                              screenRect: nil, displayID: CGMainDisplayID(), createdAt: Date(), savedURL: nil)
        let controller = try EditorWindowController(capture: capture, registry: EditorRegistry(), host: nil)
        addTeardownBlock { controller.close() }
        return controller
    }

    /// On screen for the window server, but invisible and click-through;
    /// returns once the system has drawn it.
    @discardableResult
    private func show(_ controller: EditorWindowController) throws -> NSWindow {
        let window = try XCTUnwrap(controller.window)
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.orderFrontRegardless()
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        return window
    }

    private func fade(on view: NSView) -> CATransition? {
        view.layer?.animation(forKey: Motion.fadeKey) as? CATransition
    }

    private func controlPoints(_ f: CAMediaTimingFunction) -> [Float] {
        var a: [Float] = [0, 0], b: [Float] = [0, 0]
        f.getControlPoint(at: 1, values: &a)
        f.getControlPoint(at: 2, values: &b)
        return a + b
    }

    private func assertFades(_ view: NSView, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        guard let fade = fade(on: view) else {
            XCTFail("\(what) fades", file: file, line: line)
            return
        }
        XCTAssertEqual(fade.type, .fade, file: file, line: line)
        XCTAssertEqual(fade.duration, Motion.currentDuration, file: file, line: line)
        XCTAssertEqual(fade.timingFunction.map(controlPoints), controlPoints(Motion.timing), "ease-out", file: file, line: line)
    }

    /// The alpha of `view`'s own layer at a point (in points from its
    /// bottom left), rendered from the layer's model.
    private func alpha(of view: NSView, at point: NSPoint) throws -> UInt8 {
        view.display()
        let layer = try XCTUnwrap(view.layer)
        let scale: CGFloat = 2
        let (w, h) = (Int(view.bounds.width * scale), Int(view.bounds.height * scale))
        let context = try XCTUnwrap(CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                              space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.scaleBy(x: scale, y: scale)
        layer.render(in: context)
        let bytes = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
        // The context's memory runs top down.
        let (x, y) = (Int(point.x * scale), h - 1 - Int(point.y * scale))
        return bytes[(y * w + x) * 4 + 3]
    }

    private func pointerEvent(_ type: NSEvent.EventType, in window: NSWindow) -> NSEvent {
        NSEvent.enterExitEvent(with: type, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                               context: nil, eventNumber: 0, trackingNumber: 0, userData: nil)!
    }

    func testChoosingAToolFadesTheLitSegment() throws {
        let controller = try makeController()
        try show(controller)
        let strip = controller.topBar.strip
        let arrow = try XCTUnwrap(strip.segment(for: .arrow)), move = try XCTUnwrap(strip.segment(for: .select))
        XCTAssertEqual(strip.litTools, [.select])
        XCTAssertNil(fade(on: arrow), "nothing moves at rest")
        let inside = NSPoint(x: 6, y: arrow.bounds.midY)
        XCTAssertEqual(try alpha(of: arrow, at: inside), 0, "an unlit segment has no fill of its own")

        controller.topBarChoseTool(.arrow)
        assertFades(arrow, "the newly lit tool")
        assertFades(move, "the tool let go")
        XCTAssertEqual(try alpha(of: arrow, at: inside), 255, "drawn now, the segment is already lit")
        XCTAssertEqual(try alpha(of: move, at: inside), 0)

        // Choosing the same tool again changes nothing, so nothing fades.
        arrow.layer?.removeAllAnimations()
        controller.topBarChoseTool(.arrow)
        XCTAssertNil(fade(on: arrow))
    }

    func testHoverAndPressFadeOnAPill() throws {
        let controller = try makeController()
        let window = try show(controller)
        let body = controller.topBar.saveAsButton.body
        // Inside the capsule, above the words.
        let inside = NSPoint(x: body.bounds.height / 2, y: body.bounds.height - 5)
        XCTAssertFalse(body.isHovered)
        XCTAssertEqual(try alpha(of: body, at: inside), 0, "no fill at rest: the glass shows")

        body.mouseEntered(with: pointerEvent(.mouseEntered, in: window))
        XCTAssertTrue(body.isHovered)
        assertFades(body, "the hover fill")
        XCTAssertGreaterThan(try alpha(of: body, at: inside), 0, "a faint fill under the pointer")

        body.layer?.removeAllAnimations()
        body.mouseExited(with: pointerEvent(.mouseExited, in: window))
        XCTAssertFalse(body.isHovered)
        assertFades(body, "the hover fill going")
        XCTAssertEqual(try alpha(of: body, at: inside), 0)

        // The button's own tracking sets the pressed look; it fades too.
        body.layer?.removeAllAnimations()
        body.isHighlighted = true
        XCTAssertGreaterThan(try alpha(of: body, at: inside), 0, "pressed")
        assertFades(body, "the pressed fill")
        body.layer?.removeAllAnimations()
        body.isHighlighted = false
        XCTAssertEqual(try alpha(of: body, at: inside), 0)
        assertFades(body, "the pressed fill going")

        // A pill hidden under the pointer (crop mode) is not left hovered.
        body.mouseEntered(with: pointerEvent(.mouseEntered, in: window))
        controller.topBarTogglePanel(.crop)
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        XCTAssertTrue(controller.topBar.saveAsButton.isHiddenOrHasHiddenAncestor)
        XCTAssertFalse(body.isHovered)
    }

    func testAPanelButtonTurningLitFades() throws {
        let controller = try makeController()
        try show(controller)
        let crop = try XCTUnwrap(controller.topBar.panelButtons[.crop])
        XCTAssertNil(fade(on: crop.body))
        controller.topBarTogglePanel(.crop)
        XCTAssertTrue(crop.isLit)
        assertFades(crop.body, "the Crop button lighting")
        XCTAssertEqual(try alpha(of: crop.body, at: NSPoint(x: 6, y: crop.body.bounds.midY)), 255, "lit at once in the model")
        crop.body.layer?.removeAllAnimations()
        controller.topBarTogglePanel(.crop)
        XCTAssertFalse(crop.isLit)
        assertFades(crop.body, "and going out")
    }

    /// Off screen (renders, a window not shown yet) every change is
    /// immediate: nothing is left to fade.
    func testNothingFadesOffScreen() throws {
        let controller = try makeController()
        let strip = controller.topBar.strip
        controller.topBarChoseTool(.arrow)
        controller.topBarTogglePanel(.crop)
        for view in strip.segments as [NSView] + [controller.topBar.panelButtons[.crop]!.body, controller.topBar.doneButton.body] {
            XCTAssertNil(fade(on: view), "\(view)")
        }
    }
}
