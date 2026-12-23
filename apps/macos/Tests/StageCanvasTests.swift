import AppKit
import XCTest
@testable import NotBoringScreenshot

/// The canvas over the stage, and crop mode's turn, flip, fill and image
/// size controls. Built off screen.
@MainActor
final class StageCanvasTests: XCTestCase {
    private func makeController(width: Int = 400, height: Int = 300) throws -> EditorWindowController {
        let folder = try makeTempFolder("StageCanvasTests")
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("capture.png")
        try ImageFileWriter.writePNG(makeTestImage(width: width, height: height), scale: 1, to: file)
        let capture = Capture(id: UUID(), fileURL: file, pixelSize: CGSize(width: width, height: height), scale: 1, kind: .area,
                              screenRect: nil, displayID: CGMainDisplayID(), createdAt: Date(), savedURL: nil)
        let controller = try EditorWindowController(capture: capture, registry: EditorRegistry(), host: nil)
        addTeardownBlock { controller.close() }
        controller.window?.setFrame(NSRect(x: 0, y: 0, width: 1100, height: 720), display: false)
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        controller.canvas.fitToWindow()
        return controller
    }

    private func startCropping(_ controller: EditorWindowController) {
        controller.topBarTogglePanel(.crop)
        controller.window?.contentView?.layoutSubtreeIfNeeded()
    }

    private func rect(_ r: FfiRect) -> CGRect { CGRect(x: CGFloat(r.x), y: CGFloat(r.y), width: CGFloat(r.w), height: CGFloat(r.h)) }

    private func padded(_ padding: Float) -> FfiBackground {
        var b = defaultBackground()
        b.padding = padding
        return b
    }

    private func fire(_ title: String, in menu: NSMenu) throws {
        let item = try XCTUnwrap(menu.items.first { $0.title == title } as? ActionMenuItem, title)
        item.fire()
    }

    func testViewportFitsTheFrameNotTheCapture() throws {
        let controller = try makeController()
        let canvas = controller.canvas, editor = controller.editor
        canvas.handle(editor.setBackground(background: padded(120)))
        let frame = rect(editor.frameRect())
        XCTAssertLessThan(frame.minX, 0, "padding lies left of the capture")
        let vm = try XCTUnwrap(canvas.viewport)
        XCTAssertEqual(vm.content, frame, "the view spans the frame")
        // Fit shows the whole frame, centred, inside the margin.
        let shown = vm.viewRect(fromImage: frame)
        XCTAssertTrue(canvas.bounds.insetBy(dx: 23.5, dy: 23.5).contains(shown), "\(shown) in \(canvas.bounds)")
        XCTAssertEqual(shown.midX, canvas.bounds.midX, accuracy: 1)
        XCTAssertEqual(shown.midY, canvas.bounds.midY, accuracy: 1)
        canvas.updateLayer()
        XCTAssertFalse(canvas.showsCaptureImage, "the base shows the stage")
        XCTAssertEqual(canvas.baseLayerFrame.minX, shown.minX, accuracy: 0.5)
        XCTAssertEqual(canvas.baseLayerFrame.width, shown.width, accuracy: 0.5)

        // 100% and the zoom menu work on the frame.
        canvas.zoom(toPercent: 50)
        XCTAssertEqual(canvas.zoomPercent, 50)
        // Once the user has zoomed, a wider padding leaves the capture where
        // it is on screen; Fit takes in the new frame.
        let before = try XCTUnwrap(canvas.viewport).viewRect(fromImage: CGRect(x: 0, y: 0, width: 400, height: 300))
        canvas.handle(editor.setBackground(background: padded(200)))
        let after = try XCTUnwrap(canvas.viewport).viewRect(fromImage: CGRect(x: 0, y: 0, width: 400, height: 300))
        XCTAssertEqual(after, before)
        XCTAssertEqual(canvas.viewport?.content, rect(editor.frameRect()))
        canvas.fitToWindow()
        let wider = try XCTUnwrap(canvas.viewport)
        XCTAssertTrue(canvas.bounds.insetBy(dx: 23.5, dy: 23.5).contains(wider.viewRect(fromImage: wider.content)))
        // Removing the background while fitted fits the capture again.
        canvas.handle(editor.setBackground(background: nil))
        XCTAssertEqual(canvas.viewport?.content, CGRect(x: 0, y: 0, width: 400, height: 300))
    }

    func testTrivialStageStillShowsTheCaptureLayer() throws {
        let controller = try makeController()
        let canvas = controller.canvas, editor = controller.editor
        canvas.updateLayer()
        XCTAssertTrue(canvas.showsCaptureImage)
        XCTAssertEqual(canvas.viewport?.content, CGRect(x: 0, y: 0, width: 400, height: 300))
        // A crop inside the capture still shows the capture, dimmed outside.
        startCropping(controller)
        controller.cropTyped(200, in: .width)
        controller.cropApply()
        canvas.updateLayer()
        XCTAssertTrue(canvas.showsCaptureImage)
        XCTAssertEqual(canvas.viewport?.content, CGRect(x: 0, y: 0, width: 400, height: 300))
        // Turned, the core draws it.
        canvas.handle(editor.rotateLeft())
        canvas.updateLayer()
        XCTAssertFalse(canvas.showsCaptureImage)
        XCTAssertEqual(canvas.viewport?.content, CGRect(x: 0, y: 0, width: 300, height: 400))
        // Back as taken, the capture layer again.
        canvas.handle(editor.revertToOriginal())
        canvas.updateLayer()
        XCTAssertTrue(canvas.showsCaptureImage)
    }

    func testCropBarShowsFillRotateFlipAndImageSize() throws {
        let controller = try makeController()
        startCropping(controller)
        let top = controller.topBar, editor = controller.editor
        let added: [Pill] = [top.canvasFillPill, top.rotateButton, top.flipButton, top.imageSizeLabel, top.imageSizePill]
        for view in added { XCTAssertFalse(view.isHidden, "\(view)") }
        // After the size fields: fill | Rotate, Flip | Image size.
        let order: [Pill] = [top.aspectPill, top.widthField, top.swapButton, top.heightField, top.canvasFillPill, top.rotateButton,
                             top.flipButton, top.imageSizeLabel, top.imageSizePill, top.cancelButton, top.cropButton]
        let xs = order.map(\.frame.minX)
        XCTAssertEqual(xs, xs.sorted(), "\(xs)")
        for (a, b) in zip(order, order.dropFirst()) { XCTAssertLessThan(a.frame.maxX, b.frame.minX, "\(a) before \(b)") }
        let dividers = top.cropDividers
        XCTAssertTrue(dividers.allSatisfy { !$0.isHidden })
        XCTAssertTrue(dividers[0].frame.minX >= top.canvasFillPill.frame.maxX && dividers[0].frame.maxX <= top.rotateButton.frame.minX)
        XCTAssertTrue(dividers[1].frame.minX >= top.flipButton.frame.maxX && dividers[1].frame.maxX <= top.imageSizeLabel.frame.minX)
        XCTAssertEqual(top.imageSizeLabel.label.stringValue, "Image size:")
        XCTAssertEqual(top.imageSizePill.body.parts.first, .text("400 × 300 px"))
        XCTAssertEqual(top.canvasFillPill.body.accessibilityValue() as? String, "#000000", "black to begin with")

        // The fill pill's palette sets the canvas fill.
        let red = EditorPalette.presets[0].ffi
        top.makeCanvasFillPalette().onChoose?(red)
        XCTAssertEqual(editor.stage().canvasFill, red)
        XCTAssertEqual(top.canvasFillPill.body.accessibilityValue() as? String, "Red")
        // Rotate turns a quarter anticlockwise; the size follows.
        top.rotateButton.performClick()
        XCTAssertEqual(editor.stage().quarterTurns, 1)
        XCTAssertEqual(top.imageSizePill.body.parts.first, .text("300 × 400 px"))
        // Flip mirrors left to right; with Option, top to bottom.
        top.flipButton.performClick()
        XCTAssertTrue(editor.stage().flipped)
        controller.cropFlip(vertical: true)
        XCTAssertFalse(editor.stage().flipped)
        XCTAssertEqual(editor.stage().quarterTurns, 3)
        XCTAssertEqual(editor.tool(), .crop, "still cropping")
        controller.undo(nil)
        XCTAssertTrue(editor.stage().flipped, "each is one undo step")
    }

    func testImageSizeMenuSetsTheOutputScale() throws {
        let controller = try makeController()
        startCropping(controller)
        let top = controller.topBar, editor = controller.editor
        let menu = top.imageSizeMenu()
        XCTAssertEqual(menu.items.map(\.title), ["100%", "75%", "50%", "25%", "", "Custom…"])
        XCTAssertEqual(menu.items.filter { $0.state == .on }.map(\.title), ["100%"])
        try fire("50%", in: menu)
        XCTAssertEqual(editor.finalSize(), FfiSize(width: 200, height: 150))
        XCTAssertEqual(top.imageSizePill.body.parts.first, .text("200 × 150 px"))
        XCTAssertEqual(top.imageSizeMenu().items.filter { $0.state == .on }.map(\.title), ["50%"])
        try fire("25%", in: top.imageSizeMenu())
        XCTAssertEqual(editor.finalSize(), FfiSize(width: 100, height: 75))
        // A scale of one's own ticks Custom.
        controller.cropSetImageScale(0.4)
        XCTAssertEqual(top.imageSizeMenu().items.filter { $0.state == .on }.map(\.title), ["Custom…"])
        XCTAssertEqual(top.imageSizePill.body.parts.first, .text("160 × 120 px"))
    }

    func testCustomSizeRejectsBadInput() throws {
        let sheet = ImageSizeSheet(fullWidth: 400, fullHeight: 300, scale: 1)
        XCTAssertEqual(sheet.widthField.stringValue, "400")
        XCTAssertEqual(sheet.heightField.stringValue, "300")
        for bad in ["", "0", "abc", "401", "99999", "19", "-5", "1.5", " "] {
            sheet.type(bad, in: .width)
            XCTAssertNil(sheet.scale, "\"\(bad)\"")
            XCTAssertFalse(sheet.setButton.isEnabled, "\"\(bad)\"")
        }
        sheet.type("200", in: .width)
        XCTAssertEqual(sheet.scale, 0.5)
        XCTAssertEqual(sheet.heightField.stringValue, "150", "the ratio is locked")
        XCTAssertTrue(sheet.setButton.isEnabled)
        sheet.type("75", in: .height)
        XCTAssertEqual(sheet.scale, 0.25)
        XCTAssertEqual(sheet.widthField.stringValue, "100")
        sheet.type("20", in: .width)
        XCTAssertEqual(sheet.scale, 0.05, "5% is allowed")

        // Through the menu: the sheet sets the scale and closes.
        let controller = try makeController()
        startCropping(controller)
        try fire("Custom…", in: controller.topBar.imageSizeMenu())
        let open = try XCTUnwrap(controller.imageSizeSheet)
        open.type("300", in: .width)
        open.confirm()
        XCTAssertEqual(controller.editor.finalSize(), FfiSize(width: 300, height: 225))
        XCTAssertNil(controller.imageSizeSheet)
        // Cancel changes nothing.
        controller.cropCustomImageSize()
        let again = try XCTUnwrap(controller.imageSizeSheet)
        XCTAssertEqual(again.widthField.stringValue, "300", "it opens on the current size")
        again.type("100", in: .width)
        again.cancel()
        XCTAssertEqual(controller.editor.finalSize(), FfiSize(width: 300, height: 225))
        XCTAssertNil(controller.imageSizeSheet)
    }

    func testSwapInOriginalUsesTheTurnedCapture() throws {
        let controller = try makeController()
        controller.cropRotate()
        startCropping(controller)
        _ = controller.editor.setCropAspect(aspect: .original)
        controller.cropSwap()
        // The turned capture is 3:4; swapped, 4:3.
        XCTAssertEqual(controller.editor.cropAspect(), .ratio(w: 4, h: 3))
    }

    func testRevertEnablesAfterARotate() throws {
        let controller = try makeController()
        startCropping(controller)
        let revert = controller.bottomBar.revertButton
        XCTAssertFalse(revert.isEnabled)
        controller.topBar.rotateButton.performClick()
        XCTAssertTrue(revert.isEnabled)
        revert.performClick()
        XCTAssertEqual(controller.editor.stage().quarterTurns, 0)
        XCTAssertFalse(revert.isEnabled)
        controller.cropSetImageScale(0.5)
        XCTAssertTrue(revert.isEnabled, "a smaller image size is a change too")
        revert.performClick()
        XCTAssertEqual(controller.editor.finalSize(), FfiSize(width: 400, height: 300))
        // A background is not a change to the capture.
        _ = controller.editor.setBackground(background: defaultBackground())
        controller.canvasDidChange(controller.canvas)
        XCTAssertFalse(revert.isEnabled)
    }

    func testCropOutwardShowsTheFillPastTheCapture() throws {
        let controller = try makeController()
        let canvas = controller.canvas, editor = controller.editor
        _ = editor.setBackground(background: padded(80))
        canvas.refresh()
        startCropping(controller)
        canvas.updateLayer()
        XCTAssertEqual(canvas.viewport?.content, CGRect(x: 0, y: 0, width: 400, height: 300), "no background while cropping")
        XCTAssertTrue(canvas.showsCaptureImage)
        XCTAssertFalse(canvas.showsFillBand)
        _ = editor.setCanvasFill(color: FfiColor(r: 255, g: 0, b: 0, a: 255))
        let revision = editor.stageRevision()
        controller.cropTyped(600, in: .width)
        canvas.updateLayer()
        XCTAssertEqual(editor.cropDraft()?.w, 600)
        // The capture stays as it is; the fill shows past it, and nothing is
        // drawn again while the frame moves.
        XCTAssertTrue(canvas.showsCaptureImage)
        XCTAssertEqual(editor.stageRevision(), revision)
        XCTAssertEqual(canvas.viewport?.content.width, 600)
        XCTAssertTrue(canvas.showsFillBand)
        XCTAssertEqual(canvas.fillBandColor.flatMap { NSColor(cgColor: $0) }?.usingColorSpace(.sRGB)?.redComponent, 1)
        let zoom = try XCTUnwrap(canvas.viewport?.zoom)
        XCTAssertEqual(canvas.baseLayerFrame.width, 400 * zoom, accuracy: 0.5, "the base layer covers the capture only")
        controller.cropApply()
        XCTAssertEqual(editor.stage().canvas.map(rect)?.width, 600)
        XCTAssertGreaterThan(editor.finalSize().width, 600, "the background comes back around the wider canvas")
    }

    /// Capture a crop removed and an added image's canvas growth passed over
    /// shows as the canvas fill in crop mode, as the result will show it.
    func testCropModeShowsHiddenCaptureAsFill() throws {
        let controller = try makeController()
        let canvas = controller.canvas, editor = controller.editor
        startCropping(controller)
        controller.cropTyped(250, in: .width)
        controller.cropApply()
        let cut = try XCTUnwrap(editor.stage().canvas.map(rect))
        XCTAssertLessThan(cut.maxX, 390)
        _ = editor.setCanvasFill(color: FfiColor(r: 255, g: 0, b: 0, a: 255))
        canvas.handle(try editor.addImage(id: "t", rgba: Data(repeating: 0xFF, count: 60 * 40 * 4), width: 60, height: 40, scale: 1))
        startCropping(controller)
        canvas.updateLayer()
        XCTAssertFalse(canvas.showsCaptureImage, "the decoded capture would show what the crop removed")
        var out = Data(count: 400 * 300 * 4)
        try editorRenderStage(editor: editor, out: &out)
        let i = (200 * 400 + Int(cut.maxX) + 5) * 4
        XCTAssertEqual([UInt8](out[i..<i + 4]), [255, 0, 0, 255])
        let before = editor.documentJson()
        controller.cropApply()
        XCTAssertEqual(editor.documentJson(), before, "an untouched crop changes nothing")
    }
}
