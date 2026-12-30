import AppKit
import XCTest
@testable import NotBoringScreenshot

/// Crop mode: its controls replace the tools in both bars, the size fields
/// take only sensible numbers, and Esc, Return, Cancel and Crop end it
/// without closing the window. Built off screen unless a test says so.
@MainActor
final class CropModeTests: XCTestCase {
    private func makeController(width: Int = 400, height: Int = 300) throws -> EditorWindowController {
        let folder = try makeTempFolder("CropModeTests")
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("capture.png")
        try ImageFileWriter.writePNG(makeTestImage(width: width, height: height), scale: 1, to: file)
        let capture = Capture(id: UUID(), fileURL: file, pixelSize: CGSize(width: width, height: height), scale: 1, kind: .area,
                              screenRect: nil, displayID: CGMainDisplayID(), createdAt: Date(), savedURL: nil)
        let controller = try EditorWindowController(capture: capture, registry: EditorRegistry(), host: nil)
        addTeardownBlock { controller.close() }
        return controller
    }

    private func startCropping(_ controller: EditorWindowController) {
        controller.topBarTogglePanel(.crop)
        controller.window?.contentView?.layoutSubtreeIfNeeded()
    }

    private func draft(_ controller: EditorWindowController) -> FfiRect? { controller.editor.cropDraft() }

    /// Types `text` into `field` and leaves it, as Tab or a click away does.
    private func type(_ text: String, into field: FieldPill) {
        field.field.stringValue = text
        field.commit()
    }

    func testCropLayoutReplacesTheBars() throws {
        let controller = try makeController()
        let top = controller.topBar, bottom = controller.bottomBar
        startCropping(controller)
        XCTAssertEqual(controller.editor.tool(), .crop)
        XCTAssertEqual(top.panelButtons[.crop]?.isLit, true, "the Crop button stays, lit: it is the way out")
        XCTAssertFalse(top.panelButtons[.crop]?.isHidden ?? true)
        for view in top.cropControls { XCTAssertFalse(view.isHidden, "\(view)") }
        XCTAssertTrue(top.strip.isHidden, "no tool strip")
        XCTAssertTrue(top.visiblePills.isEmpty, "no options")
        XCTAssertTrue(top.saveAsButton.isHidden)
        XCTAssertTrue(top.doneButton.isHidden)
        XCTAssertEqual(top.aspectPill.body.parts.first, .text("Freeform"))
        XCTAssertEqual(top.widthField.field.stringValue, "400")
        XCTAssertEqual(top.heightField.field.stringValue, "300")
        XCTAssertEqual(top.cropButton.isLit, true, "Crop is the accent button")
        // Left to right: aspect, width, swap, height ... Cancel, Crop.
        let xs = top.cropControls.map(\.frame.minX)
        XCTAssertEqual(xs, xs.sorted())
        XCTAssertEqual(top.cropButton.frame.maxX, top.bounds.width - EditorTopBar.trailingInset)

        XCTAssertFalse(bottom.zoomPill.isHidden)
        XCTAssertFalse(bottom.snapCheckbox.isHidden)
        XCTAssertEqual(bottom.snapCheckbox.state, .on, "snapping is on")
        XCTAssertEqual(bottom.snapCheckbox.title, "Snap to edges")
        XCTAssertFalse(bottom.snapHint.isHidden)
        XCTAssertEqual(bottom.snapHint.stringValue, "Hold Command ⌘ to disable snapping.")
        XCTAssertEqual(bottom.snapHint.font, Typography.barHint)
        XCTAssertFalse(bottom.revertButton.isHidden)
        for view in [bottom.dragPill, bottom.shareButton, bottom.pinButton, bottom.copyButton, bottom.uploadButton] as [NSView] {
            XCTAssertTrue(view.isHidden, "\(view)")
        }
        controller.canvas.updateLayer()
        XCTAssertEqual(controller.canvas.layer?.backgroundColor, CanvasView.cropBackdrop, "near-black while cropping")

        top.cancelButton.performClick()
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        XCTAssertEqual(controller.editor.tool(), .select, "back to Move")
        for view in top.cropControls { XCTAssertTrue(view.isHidden, "\(view)") }
        XCTAssertFalse(top.strip.isHidden)
        XCTAssertFalse(top.doneButton.isHidden)
        XCTAssertFalse(bottom.dragPill.isHidden)
        XCTAssertTrue(bottom.snapCheckbox.isHidden)
        XCTAssertTrue(bottom.revertButton.isHidden)
        controller.canvas.updateLayer()
        XCTAssertNotEqual(controller.canvas.layer?.backgroundColor, CanvasView.cropBackdrop)
    }

    func testTypingASizeAppliesItAndBadInputIsRestored() throws {
        let controller = try makeController()
        startCropping(controller)
        let width = controller.topBar.widthField, height = controller.topBar.heightField
        type("300", into: width)
        XCTAssertEqual(draft(controller), FfiRect(x: 0, y: 0, w: 300, h: 300))
        XCTAssertEqual(width.field.stringValue, "300")
        type("120", into: height)
        XCTAssertEqual(draft(controller), FfiRect(x: 0, y: 0, w: 300, h: 120))
        for bad in ["abc", "", "0", "-4", "1.5", " ", "12px", "٣"] {
            type(bad, into: width)
            XCTAssertEqual(width.field.stringValue, "300", "\"\(bad)\" restores the applied value")
            XCTAssertEqual(draft(controller), FfiRect(x: 0, y: 0, w: 300, h: 120), "\"\(bad)\" changes nothing")
        }
        // Too large is not wrong: it reaches past the capture, up to three
        // times its size, and shows so.
        type("99999", into: width)
        XCTAssertEqual(draft(controller)?.w, 1200)
        XCTAssertEqual(width.field.stringValue, "1200")
        type("99999999999999999999", into: height)
        XCTAssertEqual(draft(controller)?.h, 900)
        XCTAssertEqual(height.field.stringValue, "900")
        // Clamped to the same value again: the field still shows it.
        type("5000", into: width)
        XCTAssertEqual(width.field.stringValue, "1200")
        XCTAssertEqual(EditorTopBar.parseCropValue(" 42 "), 42)
        XCTAssertNil(EditorTopBar.parseCropValue("+4"))
    }

    func testSwapExchangesTheFields() throws {
        let controller = try makeController()
        startCropping(controller)
        type("250", into: controller.topBar.widthField)
        type("100", into: controller.topBar.heightField)
        controller.topBar.swapButton.performClick()
        XCTAssertEqual(draft(controller).map { ($0.w, $0.h) }.map { [$0.0, $0.1] }, [100, 250])
        XCTAssertEqual(controller.topBar.widthField.field.stringValue, "100")
        XCTAssertEqual(controller.topBar.heightField.field.stringValue, "250")
        // With a ratio, the ratio turns round.
        controller.cropChoseAspect(.ratio(16, 9))
        XCTAssertEqual(controller.topBar.aspectPill.body.parts.first, .text("16:9"))
        controller.topBar.swapButton.performClick()
        XCTAssertEqual(controller.editor.cropAspect(), .ratio(w: 9, h: 16))
        XCTAssertEqual(controller.topBar.aspectPill.body.parts.first, .text("9:16"))
        let d = try XCTUnwrap(draft(controller))
        XCTAssertEqual(d.w / d.h, 9 / 16, accuracy: 0.01)
    }

    func testAspectPopupAndCustomRatio() throws {
        let controller = try makeController()
        startCropping(controller)
        let pill = controller.topBar.aspectPill
        XCTAssertEqual(pill.menu().items.filter { !$0.isSeparatorItem }.map(\.title),
                       ["Freeform", "Original", "1:1", "4:3", "5:4", "3:2", "16:9", "9:16", "Custom Ratio…"])
        XCTAssertEqual(pill.menu().items.filter { $0.state == .on }.map(\.title), ["Freeform"])
        (pill.menu().items.first { $0.title == "1:1" } as? ActionMenuItem)?.fire()
        XCTAssertEqual(draft(controller), FfiRect(x: 50, y: 0, w: 300, h: 300))
        XCTAssertEqual(pill.menu().items.filter { $0.state == .on }.map(\.title), ["1:1"])
        // Custom: the fields hold the ratio, starting from the frame's shape.
        (pill.menu().items.first { $0.title == "Custom Ratio…" } as? ActionMenuItem)?.fire()
        XCTAssertEqual(pill.body.parts.first, .text("Custom"))
        XCTAssertEqual(controller.topBar.widthField.field.stringValue, "1")
        XCTAssertEqual(controller.topBar.heightField.field.stringValue, "1")
        type("3", into: controller.topBar.widthField)
        XCTAssertEqual(controller.editor.cropAspect(), .ratio(w: 3, h: 1))
        XCTAssertEqual(controller.topBar.widthField.field.stringValue, "3")
        type("0", into: controller.topBar.heightField)
        XCTAssertEqual(controller.topBar.heightField.field.stringValue, "1", "a zero term is refused")
        XCTAssertEqual(pill.menu().items.filter { $0.state == .on }.map(\.title), ["Custom Ratio…"])
        // Leaving crop mode forgets it.
        controller.cropCancel()
        startCropping(controller)
        XCTAssertEqual(pill.body.parts.first, .text("Freeform"))
    }

    func testRevertIsDisabledUntilCropped() throws {
        let controller = try makeController()
        startCropping(controller)
        XCTAssertFalse(controller.bottomBar.revertButton.isEnabled)
        type("200", into: controller.topBar.widthField)
        controller.topBar.cropButton.performClick()
        XCTAssertEqual(controller.editor.tool(), .select)
        XCTAssertTrue(controller.editor.isCropped())
        startCropping(controller)
        XCTAssertTrue(controller.bottomBar.revertButton.isEnabled)
        XCTAssertEqual(controller.topBar.widthField.field.stringValue, "200", "the frame starts as the crop")
        controller.bottomBar.revertButton.performClick()
        XCTAssertFalse(controller.editor.isCropped())
        XCTAssertFalse(controller.bottomBar.revertButton.isEnabled)
        XCTAssertEqual(controller.topBar.widthField.field.stringValue, "400")
        XCTAssertEqual(controller.editor.tool(), .crop, "still cropping")
        controller.undo(nil)
        XCTAssertTrue(controller.editor.isCropped(), "Revert is one undo step")
    }

    func testSnapCheckboxReachesTheEditor() throws {
        let controller = try makeController()
        startCropping(controller)
        controller.bottomBar.snapCheckbox.performClick(nil)
        XCTAssertFalse(controller.editor.cropSnapping())
        XCTAssertEqual(controller.bottomBar.snapCheckbox.state, .off)
        controller.bottomBar.snapCheckbox.performClick(nil)
        XCTAssertTrue(controller.editor.cropSnapping())
    }

    func testEscCancelsCropWithoutClosingTheWindow() throws {
        let controller = try makeController()
        let window = try XCTUnwrap(controller.window)
        var closed = 0
        controller.onClose = { closed += 1 }
        // On the canvas.
        startCropping(controller)
        type("120", into: controller.topBar.widthField)
        controller.canvas.keyDown(with: keyEvent("\u{1b}", keyCode: 53))
        XCTAssertEqual(controller.editor.tool(), .select)
        XCTAssertFalse(controller.editor.isCropped(), "nothing applied")
        XCTAssertEqual(closed, 0)
        // In a size field: the field gives up, crop mode ends, the keyboard
        // goes back to the canvas.
        startCropping(controller)
        let field = controller.topBar.widthField
        XCTAssertTrue(window.makeFirstResponder(field.field))
        XCTAssertTrue(field.isEditing)
        XCTAssertTrue(controller.isTyping)
        let editor = try XCTUnwrap(window.firstResponder as? NSTextView)
        editor.string = "77"
        editor.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        XCTAssertEqual(controller.editor.tool(), .select)
        XCTAssertNotEqual(draft(controller)?.w, 77)
        XCTAssertFalse(field.isEditing)
        XCTAssertTrue(window.firstResponder === controller.canvas)
        XCTAssertFalse(controller.isTyping, "tool keys work again")
        XCTAssertEqual(closed, 0)
        XCTAssertFalse(controller.editor.isCropped())
    }

    func testReturnInAFieldAppliesTheValueThenReturnOnTheCanvasCrops() throws {
        let controller = try makeController()
        let window = try XCTUnwrap(controller.window)
        startCropping(controller)
        XCTAssertTrue(window.makeFirstResponder(controller.topBar.heightField.field))
        let editor = try XCTUnwrap(window.firstResponder as? NSTextView)
        editor.string = "150"
        editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        XCTAssertEqual(draft(controller)?.h, 150)
        XCTAssertTrue(window.firstResponder === controller.canvas, "the keyboard goes back")
        XCTAssertEqual(controller.editor.tool(), .crop, "the first Return only enters the value")
        controller.canvas.keyDown(with: keyEvent("\r", keyCode: 36))
        XCTAssertEqual(controller.editor.tool(), .select)
        XCTAssertEqual(controller.editor.finalSize(), FfiSize(width: 400, height: 150))
    }

    func testCropPressedWhileTypingTakesTheTypedValue() throws {
        let controller = try makeController()
        let window = try XCTUnwrap(controller.window)
        startCropping(controller)
        XCTAssertTrue(window.makeFirstResponder(controller.topBar.widthField.field))
        let editor = try XCTUnwrap(window.firstResponder as? NSTextView)
        editor.string = "180"
        controller.topBar.cropButton.performClick()
        XCTAssertEqual(controller.editor.finalSize(), FfiSize(width: 180, height: 300))
        XCTAssertTrue(window.firstResponder === controller.canvas)
        XCTAssertFalse(controller.isTyping)
        // A tool key while a field had the keyboard also ends cleanly.
        startCropping(controller)
        XCTAssertTrue(window.makeFirstResponder(controller.topBar.widthField.field))
        XCTAssertTrue(controller.perform(.toolArrow))
        XCTAssertEqual(controller.editor.tool(), .arrow)
        XCTAssertFalse(controller.isTyping)
    }

    func testDoneWaitsWhileCropping() throws {
        let controller = try makeController()
        var done = 0
        controller.onDone = { _ in done += 1 }
        startCropping(controller)
        controller.done(nil)
        _ = controller.window?.performKeyEquivalent(with: keyEvent("\r", .command, keyCode: 36))
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        XCTAssertEqual(done, 0, "Command-Return does nothing in crop mode")
        XCTAssertEqual(controller.editor.tool(), .crop)
    }

    /// The real window on screen (invisible, click-through): crop mode's
    /// views in both bars are laid out and drawn by the system.
    func testCropBarsAreDrawnOnScreen() throws {
        let controller = try makeController()
        let window = try XCTUnwrap(controller.window)
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.orderFrontRegardless()
        startCropping(controller)
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))

        let top = controller.topBar, bottom = controller.bottomBar
        let zoom = try XCTUnwrap(window.standardWindowButton(.zoomButton))
        let lights = zoom.convert(zoom.bounds, to: nil)
        for view in top.cropControls {
            let frame = view.convert(view.bounds, to: nil)
            XCTAssertFalse(view.isHidden, "\(view)")
            XCTAssertEqual(frame.height, view is FieldPill ? ChromeDrawing.barFieldSize.height : ChromeDrawing.barPillHeight)
            XCTAssertEqual(frame.midY, lights.midY, accuracy: 0.5, "\(view) on the traffic lights' line")
            XCTAssertTrue(top.bounds.contains(view.convert(view.bounds, to: top)), "\(view)")
        }
        for view in [top.aspectPill.body, top.cancelButton.body, top.cropButton.body, top.swapButton.body,
                     bottom.revertButton.body] as [NSView] {
            XCTAssertNotNil(view.layer?.contents, "\(view) was displayed")
        }
        let barMid = bottom.convert(bottom.bounds, to: nil).midY
        for view in [bottom.zoomPill, bottom.snapCheckbox, bottom.snapHint, bottom.revertButton] as [NSView] {
            let frame = view.convert(view.bounds, to: nil)
            XCTAssertFalse(view.isHidden, "\(view)")
            XCTAssertFalse(frame.isEmpty)
            XCTAssertEqual(frame.midY, barMid, accuracy: 1, "\(view) centred in the bar")
            XCTAssertTrue(bottom.bounds.contains(view.convert(view.bounds, to: bottom)), "\(view)")
        }
        XCTAssertLessThan(bottom.snapHint.frame.maxX, bottom.revertButton.frame.minX)
        XCTAssertEqual(controller.canvas.layer?.backgroundColor, CanvasView.cropBackdrop)
    }

    /// The narrowest window keeps everything in crop mode, in order, apart.
    func testNarrowWindowKeepsTheCropControls() throws {
        let controller = try makeController()
        let window = try XCTUnwrap(controller.window)
        window.setFrame(NSRect(x: 0, y: 0, width: 640, height: 480), display: false)
        startCropping(controller)
        let top = controller.topBar, bottom = controller.bottomBar
        top.leadingInsetOverride = 91
        top.layoutSubtreeIfNeeded()
        bottom.layoutSubtreeIfNeeded()
        // At 640 what fits shows, in order and apart: the popup, the fill,
        // Rotate and Flip; Cancel and Crop always.
        let shown = top.cropControls.filter { !$0.isHidden }
        for view in [top.aspectPill, top.canvasFillPill, top.rotateButton, top.flipButton, top.cancelButton, top.cropButton] as [Pill] {
            XCTAssertFalse(view.isHidden, "\(view)")
        }
        for (a, b) in zip(shown, shown.dropFirst()) { XCTAssertLessThan(a.frame.maxX, b.frame.minX) }
        XCTAssertFalse(bottom.snapCheckbox.isHidden)
        XCTAssertLessThan(bottom.snapHint.isHidden ? bottom.snapCheckbox.frame.maxX : bottom.snapHint.frame.maxX,
                          bottom.revertButton.frame.minX - 8)
        // Narrower still (a bar on its own): the fields go first, then the
        // popup; Cancel and Crop stay.
        let bar = EditorTopBar(frame: NSRect(x: 0, y: 0, width: 420, height: 52))
        bar.leadingInsetOverride = 91
        bar.update(try XCTUnwrap(controller.chromeState))
        bar.layoutSubtreeIfNeeded()
        XCTAssertTrue(bar.widthField.isHidden)
        XCTAssertFalse(bar.cropButton.isHidden)
        XCTAssertFalse(bar.cancelButton.isHidden)
    }
}
