import AppKit
import XCTest
@testable import NotBoringScreenshot

/// The editor's top bar: the tool strip, the option pills, the panel
/// buttons and the right-hand buttons. Built off screen; no window is shown.
@MainActor
final class EditorChromeTests: XCTestCase {
    final class Recorder: EditorTopBarDelegate {
        var tools: [Tool] = []
        var panels: [EditorPanel] = []
        var changes: [StyleChange] = []
        var saveAs = 0
        var done = 0
        func topBarChoseTool(_ tool: Tool) { tools.append(tool) }
        func topBarTogglePanel(_ panel: EditorPanel) { panels.append(panel) }
        func topBarChanged(_ change: StyleChange) { changes.append(change) }
        func topBarSaveAs() { saveAs += 1 }
        func topBarDone() { done += 1 }
    }

    static let red = FfiColor(r: 0xF8, g: 0x34, b: 0x42, a: 255)
    static let style = FfiStyle(color: red, strokeWidth: 7, filled: false, textStyle: .plain, fontSize: 30,
                                arrowStyle: .tapered, counterStyle: .numbers, effectStrength: 0)

    static func state(_ tool: Tool, selection: Tool? = nil, redaction: RedactionStyle = .pixelate, style: FfiStyle = style,
                      panels: Set<EditorPanel> = [.crop], lit: Set<EditorPanel> = [], colorNames: Bool = false) -> EditorChromeState {
        EditorChromeState(tool: tool, style: style, options: ToolOptions.options(for: tool == .select ? selection : tool, redaction: redaction),
                          redaction: redaction, spotlightForm: .roundedRect, spotlightStrength: 0.5, litPanels: lit,
                          availablePanels: panels, colorNames: colorNames)
    }

    private var recorder: Recorder!

    private func bar(_ state: EditorChromeState, width: CGFloat = 1200, leadingInset: CGFloat = 91) -> EditorTopBar {
        recorder = Recorder()
        let bar = EditorTopBar(frame: NSRect(x: 0, y: 0, width: width, height: 52))
        bar.leadingInsetOverride = leadingInset
        bar.delegate = recorder
        bar.update(state)
        bar.layoutSubtreeIfNeeded()
        return bar
    }

    private func choose(_ title: String, in pill: MenuPill, file: StaticString = #filePath, line: UInt = #line) {
        let item = pill.menu().items.first { ($0 as? ActionMenuItem)?.name == title } as? ActionMenuItem
        XCTAssertNotNil(item, "\(title) in \(pill.menu().items.map(\.title))", file: file, line: line)
        item?.fire()
    }

    private func checked(in pill: MenuPill) -> [String] {
        pill.menu().items.filter { $0.state == .on }.map { ($0 as? ActionMenuItem)?.name ?? $0.title }
    }

    func testStripHasTwelveToolsInOrderAndReportsClicks() throws {
        let bar = bar(Self.state(.select))
        XCTAssertEqual(bar.strip.tools, [.select, .rectangle, .filledRectangle, .ellipse, .line, .arrow, .text, .redaction,
                                         .spotlight, .counter, .pencil, .highlighter])
        XCTAssertEqual(bar.strip.frame.height, 24)
        XCTAssertEqual(bar.strip.frame.width, 12 * 36)
        var x: CGFloat = -1
        for segment in bar.strip.segments {
            XCTAssertEqual(segment.frame.size, NSSize(width: 36, height: 24), segment.name)
            XCTAssertGreaterThan(segment.frame.minX, x, "left to right")
            x = segment.frame.minX
        }
        try XCTUnwrap(bar.strip.segment(for: .arrow)).performClick(nil)
        try XCTUnwrap(bar.strip.segment(for: .spotlight)).performClick(nil)
        XCTAssertEqual(recorder.tools, [.arrow, .spotlight])
    }

    func testChosenToolIsTheOnlyLitSegment() {
        let bar = bar(Self.state(.arrow))
        XCTAssertEqual(bar.strip.litTools, [.arrow])
        bar.update(Self.state(.text))
        XCTAssertEqual(bar.strip.litTools, [.text])
        bar.update(Self.state(.crop, lit: [.crop]))
        XCTAssertEqual(bar.strip.litTools, [], "crop lights its own button, not a tool")
        XCTAssertEqual(bar.panelButtons[.crop]?.isLit, true)
        bar.update(Self.state(.select))
        XCTAssertEqual(bar.strip.litTools, [.select])
        XCTAssertEqual(bar.panelButtons[.crop]?.isLit, false)
    }

    func testPillsFollowTheStateAndReportChanges() throws {
        let bar = bar(Self.state(.text))
        XCTAssertEqual(bar.visiblePills, [.color, .fontSize, .textStyle])
        let frames = bar.visiblePills.map { bar.pill(for: $0).frame }
        XCTAssertEqual(Set(frames.map(\.height)), [26], "every pill is 26 high")
        XCTAssertEqual(Set(frames.map(\.minY)), [frames[0].minY], "on one line")
        XCTAssertEqual(frames[0].minX, bar.strip.frame.maxX + 12, "12 after the strip")
        for (a, b) in zip(frames, frames.dropFirst()) { XCTAssertEqual(b.minX - a.maxX, 6, "6 apart") }
        XCTAssertEqual(bar.saveAsButton.frame.height, 26)
        XCTAssertEqual(bar.doneButton.frame.maxX, 1200 - 9)
        XCTAssertEqual(bar.doneButton.frame.minX - bar.saveAsButton.frame.maxX, 6)

        // Font size: the table, the current one ticked.
        XCTAssertEqual(bar.fontSizePill.menu().items.map(\.title), fontSizes().map { "\(Int($0)) pt" })
        XCTAssertEqual(checked(in: bar.fontSizePill), ["30 pt"])
        choose("24 pt", in: bar.fontSizePill)
        XCTAssertEqual(recorder.changes.last, .fontSize(24))
        choose("Outlined", in: bar.textStylePill)
        XCTAssertEqual(recorder.changes.last, .textStyle(.outlined))
        XCTAssertEqual(checked(in: bar.textStylePill), ["Standard"])

        // Colour: the palette.
        let palette = bar.makeColorPalette()
        XCTAssertEqual(palette.dots.map(\.preset.name), EditorPalette.presets.map(\.name))
        XCTAssertEqual(palette.dots.filter(\.isCurrent).map(\.preset.name), ["Red"])
        palette.choose(EditorPalette.presets[5])
        XCTAssertEqual(recorder.changes.last, .color(EditorPalette.presets[5].ffi))

        // Arrow: width and style.
        bar.update(Self.state(.arrow))
        bar.layoutSubtreeIfNeeded()
        XCTAssertEqual(bar.visiblePills, [.color, .strokeWidth, .arrowStyle])
        let widths = bar.strokePill.menu().items
        XCTAssertEqual(widths.compactMap { ($0 as? ActionMenuItem)?.name }, ["1 pt", "3 pt", "7 pt", "10 pt", "15 pt", "25 pt"])
        XCTAssertTrue(widths.allSatisfy { $0.title.isEmpty }, "samples only")
        XCTAssertTrue(bar.strokePill.menu().items.allSatisfy { $0.image != nil }, "each row shows a sample")
        XCTAssertEqual(checked(in: bar.strokePill), ["7 pt"])
        choose("10 pt", in: bar.strokePill)
        XCTAssertEqual(recorder.changes.last, .strokeWidth(10))
        XCTAssertEqual(checked(in: bar.arrowStylePill), ["Standard"])
        choose("Double", in: bar.arrowStylePill)
        XCTAssertEqual(recorder.changes.last, .arrowStyle(.double))

        // Counter: numbering, the number to start from, the sizes.
        bar.update(Self.state(.counter))
        let counterMenu = bar.counterStylePill.menu()
        XCTAssertEqual(counterMenu.items.map(\.title), ["1, 2, 3, 4 …", "A, B, C, D …", "I, II, III, IV …", "a, b, c, d …", "", "Starting number:", "", "Size:"])
        choose("I, II, III, IV …", in: bar.counterStylePill)
        XCTAssertEqual(recorder.changes.last, .counterStyle(.roman))
        let start = try XCTUnwrap(counterMenu.items[5].view as? StartingNumberRow)
        XCTAssertEqual(start.field.stringValue, "1")
        start.field.stringValue = "12"
        start.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
        XCTAssertEqual(recorder.changes.last, .nextNumber(12))
        XCTAssertEqual(start.stepper.integerValue, 12, "the stepper goes on from what was typed")
        let count = recorder.changes.count
        for wrong in ["", "0", "10000", "x", "-3"] {
            start.field.stringValue = wrong
            start.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
        }
        XCTAssertEqual(recorder.changes.count, count, "no change for what is not a number from 1 to 9999")
        let sizes = try XCTUnwrap(counterMenu.items.last?.submenu)
        XCTAssertEqual(sizes.items.map(\.title), ["11 pt", "14 pt", "20 pt", "24 pt", "31 pt", "45 pt"])
        XCTAssertEqual(sizes.items.filter { $0.state == .on }.map(\.title), ["20 pt"])
        (sizes.items[5] as? ActionMenuItem)?.fire()
        XCTAssertEqual(recorder.changes.last, .strokeWidth(25), "a size is a width's")

        // The lock of the pencil and highlighter, closed at first.
        for tool in [Tool.pencil, .highlighter] {
            var state = Self.state(tool)
            bar.update(state)
            bar.layoutSubtreeIfNeeded()
            XCTAssertEqual(bar.visiblePills, [.color, .strokeWidth, .lock])
            bar.lockButton.performClick()
            XCTAssertEqual(recorder.changes.last, .drawsOver(false))
            state.drawsOver = false
            bar.update(state)
            bar.lockButton.performClick()
            XCTAssertEqual(recorder.changes.last, .drawsOver(true))
        }

        // Redaction: style and strength.
        bar.update(Self.state(.redaction))
        bar.layoutSubtreeIfNeeded()
        XCTAssertEqual(bar.visiblePills, [.redactionStyle, .redactionStrength])
        XCTAssertEqual(bar.redactionStylePill.menu().items.map(\.title), ["Pixelate", "Blur (secure)", "Blur (smooth)", "Black Out"])
        choose("Blur (smooth)", in: bar.redactionStylePill)
        XCTAssertEqual(recorder.changes.last, .redactionStyle(.blur))
        XCTAssertEqual(bar.redactionStrengthPill.defaultValue, 0, "the tick is at the left end")
        bar.redactionStrengthPill.slider.doubleValue = 0.6
        let slider = bar.redactionStrengthPill.slider
        XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(slider.action), to: slider.target, from: slider))
        XCTAssertEqual(recorder.changes.last, .redactionStrength(0.6))
        XCTAssertFalse(slider.isContinuous, "one change per drag: one undo step")

        // Spotlight: shape and dimming.
        bar.update(Self.state(.spotlight))
        bar.layoutSubtreeIfNeeded()
        XCTAssertEqual(bar.visiblePills, [.spotlightForm, .spotlightStrength])
        XCTAssertEqual(checked(in: bar.spotlightFormPill), ["Rounded Rectangle"])
        choose("Ellipse", in: bar.spotlightFormPill)
        XCTAssertEqual(recorder.changes.last, .spotlightForm(.ellipse))
        XCTAssertEqual(bar.spotlightStrengthPill.defaultValue, Double(spotlightDefaultStrength()), accuracy: 0.001)
        XCTAssertEqual(bar.spotlightStrengthPill.slider.minValue, 0.2, accuracy: 0.001)
        XCTAssertEqual(bar.spotlightStrengthPill.slider.maxValue, 0.9, accuracy: 0.001)

        // Move with nothing selected: no pills.
        bar.update(Self.state(.select))
        bar.layoutSubtreeIfNeeded()
        XCTAssertEqual(bar.visiblePills, [])

        bar.saveAsButton.performClick()
        bar.doneButton.performClick()
        XCTAssertEqual(recorder.saveAs, 1)
        XCTAssertEqual(recorder.done, 1)
        XCTAssertEqual(bar.doneButton.body.keyEquivalent, "\r")
        XCTAssertEqual(bar.doneButton.body.keyEquivalentModifierMask, [.command])
    }

    func testColourPillShowsTheNameOnlyWhenAsked() {
        let bar = bar(Self.state(.rectangle))
        XCTAssertTrue(bar.colorPill.nameLabel.isHidden)
        XCTAssertEqual(bar.colorPill.nameLabel.stringValue, "Red")
        let narrow = bar.colorPill.frame.width
        bar.update(Self.state(.rectangle, colorNames: true))
        bar.layoutSubtreeIfNeeded()
        XCTAssertFalse(bar.colorPill.nameLabel.isHidden)
        XCTAssertGreaterThan(bar.colorPill.frame.width, narrow + 20, "the pill makes room for the name")
        let label = bar.colorPill.nameLabel.convert(bar.colorPill.nameLabel.bounds, to: bar)
        XCTAssertTrue(bar.colorPill.frame.contains(label), "the name sits inside the pill")
        let palette = bar.makeColorPalette()
        XCTAssertEqual(palette.subviews.compactMap { ($0 as? NSTextField)?.stringValue }.filter { $0 == "Orange" }, ["Orange"],
                       "names under the dots")
    }

    /// A disabled button fades its symbols as much as its words.
    func testADisabledButtonsSymbolIsFaint() throws {
        let square = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { rect in
            NSColor.black.setFill()
            rect.fill()
            return true
        }
        square.isTemplate = true
        let body = PillBody(name: "Square")
        body.parts = [.image(square)]
        body.frame = NSRect(x: 0, y: 0, width: 40, height: ChromeDrawing.pillHeight)
        func ink() throws -> CGFloat {
            let rep = try XCTUnwrap(body.bitmapImageRepForCachingDisplay(in: body.bounds))
            body.cacheDisplay(in: body.bounds, to: rep)
            return try XCTUnwrap(rep.colorAt(x: rep.pixelsWide / 2, y: rep.pixelsHigh / 2)).alphaComponent
        }
        XCTAssertGreaterThan(try ink(), 0.8)
        body.isEnabled = false
        XCTAssertEqual(try ink(), ChromeDrawing.disabledAlpha, accuracy: 0.1)
    }

    func testUnavailablePanelsAreAbsent() throws {
        let bar = bar(Self.state(.select))
        XCTAssertEqual(bar.visiblePanels, [.crop])
        let crop = try XCTUnwrap(bar.panelButtons[.crop])
        XCTAssertEqual(crop.frame, NSRect(x: 91, y: 13, width: 36, height: 26))
        XCTAssertEqual(bar.strip.frame.minX, crop.frame.maxX + 12)
        crop.performClick()
        XCTAssertEqual(recorder.panels, [.crop])

        bar.update(Self.state(.select, panels: Set(EditorPanel.allCases)))
        bar.layoutSubtreeIfNeeded()
        XCTAssertEqual(bar.visiblePanels, [.crop, .addScreenshot, .background])
        let frames = bar.visiblePanels.compactMap { bar.panelButtons[$0]?.frame }
        for (a, b) in zip(frames, frames.dropFirst()) { XCTAssertEqual(b.minX - a.maxX, 6) }

        bar.update(Self.state(.select, panels: []))
        bar.layoutSubtreeIfNeeded()
        XCTAssertEqual(bar.visiblePanels, [])
        XCTAssertEqual(bar.strip.frame.minX, 91, "the strip moves up to the edge")
    }

    func testNarrowBarDropsOptionsButKeepsDone() throws {
        // The real window, at its narrowest, with the traffic lights where
        // the system puts them.
        let folder = try makeTempFolder("EditorChromeTests")
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("capture.png")
        try ImageFileWriter.writePNG(makeTestImage(width: 200, height: 100), scale: 1, to: file)
        let capture = Capture(id: UUID(), fileURL: file, pixelSize: CGSize(width: 200, height: 100), scale: 1, kind: .area,
                              screenRect: nil, displayID: CGMainDisplayID(), createdAt: Date(), savedURL: nil)
        let controller = try EditorWindowController(capture: capture, registry: EditorRegistry(), host: nil)
        defer { controller.close() }
        let window = try XCTUnwrap(controller.window)
        let zoom = try XCTUnwrap(window.standardWindowButton(.zoomButton))
        let bar = controller.topBar

        for width in [1200, 900, 640] as [CGFloat] {
            window.setFrame(NSRect(x: 0, y: 0, width: width, height: 600), display: false)
            for command in [EditorCommand.toolText, .toolArrow, .toolRedaction, .toolSpotlight] {
                XCTAssertTrue(controller.perform(command))
                window.contentView?.layoutSubtreeIfNeeded()
                let options = try XCTUnwrap(controller.chromeState).options
                let label = "\(command) at \(width)"
                XCTAssertTrue(bar.bounds.contains(bar.doneButton.frame), "Done stays inside: \(label)")
                XCTAssertFalse(bar.doneButton.isHidden, label)
                XCTAssertFalse(bar.saveAsButton.isHidden, label)
                XCTAssertGreaterThanOrEqual(bar.strip.frame.minX, zoom.convert(zoom.bounds, to: bar).maxX + 12, label)
                XCTAssertLessThanOrEqual(bar.strip.frame.maxX, bar.saveAsButton.frame.minX - 12, "the strip is whole: \(label)")
                XCTAssertEqual(bar.strip.segments.last?.frame.maxX, bar.strip.bounds.width, label)
                XCTAssertEqual(Array(options.prefix(bar.visiblePills.count)), bar.visiblePills, "dropped from the right: \(label)")
                for option in bar.visiblePills {
                    XCTAssertLessThanOrEqual(bar.pill(for: option).frame.maxX, bar.saveAsButton.frame.minX - 12, label)
                }
                if width == 1200 { XCTAssertEqual(bar.visiblePills, options, "all fit at 1200: \(label)") }
            }
        }
        XCTAssertEqual(window.frame.width, 640)
        XCTAssertEqual(window.minSize.width, 640, "the window goes no narrower")
        // At 640 the three panel buttons and the strip still fit at their full spacing.
        XCTAssertEqual(bar.visiblePanels, [.crop, .addScreenshot, .background])
        let frames = bar.visiblePanels.compactMap { bar.panelButtons[$0]?.frame }
        for (a, b) in zip(frames, frames.dropFirst()) { XCTAssertEqual(b.minX - a.maxX, 6) }
        XCTAssertEqual(bar.strip.frame.minX, try XCTUnwrap(frames.last).maxX + 12)
    }

    private func makeController() throws -> EditorWindowController {
        let folder = try makeTempFolder("EditorChromeTests")
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("capture.png")
        try ImageFileWriter.writePNG(makeTestImage(width: 200, height: 100), scale: 1, to: file)
        let capture = Capture(id: UUID(), fileURL: file, pixelSize: CGSize(width: 200, height: 100), scale: 1, kind: .area,
                              screenRect: nil, displayID: CGMainDisplayID(), createdAt: Date(), savedURL: nil)
        let controller = try EditorWindowController(capture: capture, registry: EditorRegistry(), host: nil)
        addTeardownBlock { controller.close() }
        return controller
    }

    func testTopBarChangesReachTheEditor() throws {
        let controller = try makeController()
        controller.topBarChoseTool(.arrow)
        XCTAssertEqual(controller.editor.tool(), .arrow)
        XCTAssertEqual(controller.topBar.strip.litTools, [.arrow])
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        XCTAssertEqual(controller.topBar.visiblePills, [.color, .strokeWidth, .arrowStyle])

        controller.topBarChanged(.arrowStyle(.double))
        controller.topBarChanged(.strokeWidth(10))
        controller.topBarChanged(.color(EditorPalette.presets[5].ffi))
        XCTAssertEqual(controller.editor.style().arrowStyle, .double)
        XCTAssertEqual(controller.editor.style().strokeWidth, 10)
        XCTAssertEqual(controller.editor.style().color, EditorPalette.presets[5].ffi)
        XCTAssertEqual(controller.topBar.colorPill.nameLabel.stringValue, "Teal", "the bar follows")

        controller.topBarChanged(.fontSize(24))
        controller.topBarChanged(.textStyle(.outlined))
        controller.topBarChanged(.counterStyle(.roman))
        controller.topBarChanged(.redactionStrength(0.5))
        let style = controller.editor.style()
        XCTAssertEqual(style.fontSize, 24)
        XCTAssertEqual(style.textStyle, .outlined)
        XCTAssertEqual(style.counterStyle, .roman)
        XCTAssertEqual(style.effectStrength, 0.5)

        controller.topBarChanged(.nextNumber(5))
        XCTAssertEqual(controller.editor.nextCounterNumber(), 5)
        XCTAssertEqual(controller.chromeState?.nextNumber, 5)
        controller.topBarChanged(.drawsOver(false))
        XCTAssertFalse(controller.editor.drawsOver())
        XCTAssertEqual(controller.chromeState?.drawsOver, false)
        controller.topBarChanged(.spotlightForm(.ellipse))
        controller.topBarChanged(.spotlightStrength(0.8))
        XCTAssertEqual(controller.editor.spotlightForm(), .ellipse)
        XCTAssertEqual(controller.editor.spotlightStrength(), 0.8, accuracy: 0.001)
        controller.topBarChanged(.redactionStyle(.blur))
        XCTAssertEqual(controller.editor.redactionStyle(), .blur)
        XCTAssertEqual(controller.chromeState?.spotlightForm, .ellipse)
        XCTAssertEqual(controller.chromeState?.redaction, .blur)
    }

    func testCropButtonTogglesCropAndTheKeyboardGoesBackToTheCanvas() throws {
        let controller = try makeController()
        let window = try XCTUnwrap(controller.window)
        window.makeFirstResponder(nil)
        controller.topBarTogglePanel(.crop)
        XCTAssertEqual(controller.editor.tool(), .crop)
        XCTAssertEqual(controller.chromeState?.litPanels, [.crop])
        XCTAssertEqual(controller.topBar.panelButtons[.crop]?.isLit, true)
        XCTAssertEqual(controller.topBar.strip.litTools, [])
        XCTAssertTrue(window.firstResponder === controller.canvas, "keys go to the canvas: Return applies the crop")
        controller.topBarTogglePanel(.crop)
        XCTAssertEqual(controller.editor.tool(), .select, "a second click leaves crop")
        XCTAssertEqual(controller.topBar.panelButtons[.crop]?.isLit, false)
        XCTAssertTrue(controller.perform(.toolCrop), "K still crops")
        XCTAssertEqual(controller.topBar.panelButtons[.crop]?.isLit, true)
        XCTAssertEqual(controller.toolTip(for: .crop), "Crop (K)")
        XCTAssertEqual(controller.toolTip(for: .spotlight), "Spotlight (H)")
        controller.topBarTogglePanel(.addScreenshot)
        XCTAssertEqual(controller.editor.tool(), .crop, "Add Screenshot does nothing while cropping")
    }

    // MARK: Bottom bar

    final class BottomRecorder: EditorBottomBarDelegate {
        var zooms: [ZoomChoice] = []
        var shares = 0, pins = 0, copies = 0, uploads = 0
        func bottomBarZoom(_ choice: ZoomChoice) { zooms.append(choice) }
        func bottomBarShare(from view: NSView) { shares += 1 }
        func bottomBarPin() { pins += 1 }
        func bottomBarCopy() { copies += 1 }
        func bottomBarUpload() { uploads += 1 }
    }

    func testZoomMenuChoicesReachTheDelegate() throws {
        let recorder = BottomRecorder()
        let bar = EditorBottomBar(frame: NSRect(x: 0, y: 0, width: 1100, height: 52))
        bar.delegate = recorder
        bar.update(zoomPercent: 100, showsUpload: false)
        bar.layoutSubtreeIfNeeded()
        let menu = bar.zoomPill.menu()
        XCTAssertEqual(menu.items.map(\.title), ["Zoom to Fit", "50%", "100%", "200%", "400%", "", "Zoom In", "Zoom Out"])
        XCTAssertEqual(menu.items.filter { $0.state == .on }.map { ($0 as? ActionMenuItem)?.name ?? $0.title }, ["100%"])
        for title in ["Zoom to Fit", "200%", "Zoom In", "Zoom Out", "50%"] {
            (menu.items.first { ($0 as? ActionMenuItem)?.name == title } as? ActionMenuItem)?.fire()
        }
        XCTAssertEqual(recorder.zooms, [.fit, .percent(200), .zoomIn, .zoomOut, .percent(50)])

        // Layout: zoom at the left, Drag Me in the middle, actions at the right.
        XCTAssertEqual(bar.zoomPill.frame.minX, 13)
        XCTAssertEqual(bar.dragPill.frame.midX, 550, accuracy: 1)
        XCTAssertEqual(bar.actionButtons.last?.frame.maxX, 1100 - 13)
        for button in bar.actionButtons { XCTAssertEqual(button.frame.size, NSSize(width: 36, height: 26)) }
        let frames = bar.actionButtons.map(\.frame)
        for (a, b) in zip(frames, frames.dropFirst()) { XCTAssertEqual(b.minX - a.maxX, 6) }
        for view in [bar.zoomPill, bar.dragPill] + bar.actionButtons { XCTAssertEqual(view.frame.midY, 26, accuracy: 0.5, "one line") }
        bar.shareButton.performClick()
        bar.pinButton.performClick()
        bar.copyButton.performClick()
        XCTAssertEqual([recorder.shares, recorder.pins, recorder.copies, recorder.uploads], [1, 1, 1, 0])

        // The controller zooms the canvas and the pill follows.
        let controller = try makeController()
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        XCTAssertEqual(controller.canvas.zoomPercent, 100, "a small capture opens at 100%")
        controller.bottomBarZoom(.percent(200))
        XCTAssertEqual(controller.canvas.zoomPercent, 200)
        XCTAssertEqual(controller.bottomBar.zoomPercent, 200)
        controller.bottomBarZoom(.zoomOut)
        XCTAssertEqual(controller.canvas.zoomPercent, 160)
        controller.bottomBarZoom(.fit)
        XCTAssertEqual(controller.bottomBar.zoomPercent, 100)
    }

    func testUploadButtonOnlyWithCloud() {
        let bar = EditorBottomBar(frame: NSRect(x: 0, y: 0, width: 1100, height: 52))
        bar.update(zoomPercent: 100, showsUpload: false)
        bar.layoutSubtreeIfNeeded()
        XCTAssertEqual(bar.actionButtons.map(\.name), ["Share", "Pin", "Copy"])
        XCTAssertTrue(bar.uploadButton.isHidden)
        bar.update(zoomPercent: 100, showsUpload: true)
        bar.layoutSubtreeIfNeeded()
        XCTAssertEqual(bar.actionButtons.map(\.name), ["Share", "Pin", "Copy", "Upload"])
        XCTAssertFalse(bar.uploadButton.isHidden)
        XCTAssertEqual(bar.uploadButton.frame.maxX, 1100 - 13)
    }

    @MainActor
    final class RecordingHost: EditorHost {
        let isCloudAvailable = false
        let dragFile: URL
        var flattened = 0, dragCopies = 0
        var dragsEnded: [Bool] = []
        init(dragFile: URL) { self.dragFile = dragFile }
        func regularWindowDidOpen() {}
        func regularWindowDidClose() {}
        func editorDidFlatten(_ capture: Capture) { flattened += 1 }
        func editorCopy(_ capture: Capture) {}
        func editorSave(_ capture: Capture, askingWhere: Bool) -> Capture? { nil }
        func editorUpload(_ capture: Capture) {}
        func editorPin(_ capture: Capture) {}
        func editorDragCopy(_ capture: Capture) -> URL? {
            dragCopies += 1
            return dragFile
        }
        func editorDragEnded(_ capture: Capture, succeeded: Bool) { dragsEnded.append(succeeded) }
        func showError(_ message: String) {}
    }

    func testDragMeStartsADragOfTheFlattenedFile() throws {
        let folder = try makeTempFolder("EditorChromeTests")
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("capture.png")
        try ImageFileWriter.writePNG(makeTestImage(width: 200, height: 100), scale: 1, to: file)
        let capture = Capture(id: UUID(), fileURL: file, pixelSize: CGSize(width: 200, height: 100), scale: 1, kind: .area,
                              screenRect: nil, displayID: CGMainDisplayID(), createdAt: Date(), savedURL: nil)
        let copy = folder.appendingPathComponent("Screenshot.png")
        let host = RecordingHost(dragFile: copy)
        let controller = try EditorWindowController(capture: capture, registry: EditorRegistry(), host: host)
        defer { controller.close() }
        let drag = controller.bottomBar.dragPill.body
        XCTAssertEqual(drag.fileForDrag?(), copy, "the readably named copy")
        XCTAssertEqual(host.flattened, 1, "flattened first")
        XCTAssertEqual(host.dragCopies, 1)
        let item = DragHandleView.draggingItem(for: copy)
        XCTAssertEqual(item.item as? NSURL, copy as NSURL, "the drag carries the file")
        drag.dragEnded?(.copy)
        drag.dragEnded?([])
        XCTAssertEqual(host.dragsEnded, [true, false])
        XCTAssertEqual(drag.accessibilityLabel(), "Drag the annotated image")

        // Share offers the same copy to the system's services.
        var shown: [NSSharingServicePicker] = []
        controller.presentSharing = { picker, _ in shown.append(picker) }
        controller.bottomBarShare(from: controller.bottomBar.shareButton)
        XCTAssertEqual(shown.count, 1)
        XCTAssertEqual(host.dragCopies, 2)
        controller.sharingServicePicker(shown[0], didChoose: nil)
        XCTAssertEqual(host.dragsEnded.last, false, "nothing chosen: the copy goes")
    }

    func testToolKeysTypeLettersWhileEditingText() throws {
        let controller = try makeController()
        XCTAssertTrue(controller.perform(.toolText))
        let none = Modifiers(shift: false, option: false, command: false)
        guard case .beginTextEdit(let request) = controller.editor.pointerDown(p: FfiPoint(x: 40, y: 40), m: none, zoom: 1, clickCount: 1)
        else { return XCTFail("the Text tool starts a text edit") }
        controller.canvas(controller.canvas, beginTextEdit: request)
        XCTAssertTrue(controller.isTyping)
        for key in ["r", "a", "v", "h", "k", "="] {
            XCTAssertFalse(controller.handleShortcut(keyEvent(key)), "\(key) is typed, not a tool")
        }
        XCTAssertEqual(controller.editor.tool(), .text)
        XCTAssertEqual(controller.editor.style().strokeWidth, 7)
    }

    func testUploadAndCloudNeverAppearHere() {
        let bar = bar(Self.state(.arrow, panels: Set(EditorPanel.allCases)))
        func texts(in view: NSView) -> [String] {
            var found = [view.accessibilityLabel(), view.toolTip, (view as? NSButton)?.title, (view as? NSTextField)?.stringValue]
                .compactMap { $0 }
            for subview in view.subviews { found += texts(in: subview) }
            return found
        }
        let all = texts(in: bar).joined(separator: " ").lowercased()
        XCTAssertFalse(all.contains("upload"), all)
        XCTAssertFalse(all.contains("cloud"), all)
    }

    /// The real window on screen (invisible, click-through): the bar lines
    /// up with the traffic lights and its views are drawn by the system.
    func testTopBarAlignsWithTheTrafficLights() throws {
        let folder = try makeTempFolder("EditorChromeTests")
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("capture.png")
        try ImageFileWriter.writePNG(makeTestImage(width: 200, height: 100), scale: 1, to: file)
        let capture = Capture(id: UUID(), fileURL: file, pixelSize: CGSize(width: 200, height: 100), scale: 1, kind: .area,
                              screenRect: nil, displayID: CGMainDisplayID(), createdAt: Date(), savedURL: nil)
        let controller = try EditorWindowController(capture: capture, registry: EditorRegistry(), host: nil)
        let window = try XCTUnwrap(controller.window)
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.orderFrontRegardless()
        defer { controller.close() }
        XCTAssertTrue(controller.perform(.toolArrow))
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))

        let zoom = try XCTUnwrap(window.standardWindowButton(.zoomButton))
        let lights = zoom.convert(zoom.bounds, to: nil)
        let bar = controller.topBar
        let barFrame = bar.convert(bar.bounds, to: nil)
        XCTAssertEqual(barFrame.maxY, window.frame.height, accuracy: 0.5, "the bar starts at the window's top")
        XCTAssertEqual(barFrame.midY, lights.midY, accuracy: 0.5, "the traffic lights sit centred in the bar")
        let crop = try XCTUnwrap(bar.panelButtons[.crop])
        XCTAssertGreaterThanOrEqual(crop.convert(crop.bounds, to: nil).minX, lights.maxX + 12 - 0.5)
        XCTAssertEqual(crop.convert(crop.bounds, to: nil).midY, lights.midY, accuracy: 0.5, "controls on the lights' line")
        let canvasFrame = controller.canvas.convert(controller.canvas.bounds, to: nil)
        XCTAssertEqual(canvasFrame.maxY, barFrame.minY, accuracy: 0.5, "the canvas starts under the bar")

        // Drawn by the system (nothing here draws by hand): every segment
        // and pill has its pixels, and the chosen tool's are the accent.
        let drawn: [NSView] = bar.strip.segments + bar.visiblePills.map { bar.pill(for: $0) }
            + [bar.saveAsButton.body, bar.doneButton.body, crop.body]
        for view in drawn {
            XCTAssertFalse(view.frame.isEmpty, "\(view)")
            XCTAssertTrue(bar.bounds.contains(view.convert(view.bounds, to: bar)), "\(view)")
        }
        for view in bar.strip.segments + [bar.saveAsButton.body, bar.doneButton.body] {
            XCTAssertNotNil(view.layer?.contents, "\(view) was displayed")
        }
        // The bottom bar, at the window's bottom, its pills drawn too.
        let bottom = controller.bottomBar
        let bottomFrame = bottom.convert(bottom.bounds, to: nil)
        XCTAssertEqual(bottomFrame.minY, 0, accuracy: 0.5)
        XCTAssertEqual(bottomFrame.height, 52)
        XCTAssertEqual(canvasFrame.minY, bottomFrame.maxY, accuracy: 0.5, "the canvas ends at the bottom bar")
        for view in [bottom.dragPill.body, bottom.zoomPill.body, bottom.copyButton.body] as [NSView] {
            XCTAssertFalse(view.frame.isEmpty, "\(view)")
            XCTAssertNotNil(view.layer?.contents, "\(view) was displayed")
        }
        // Text in every pill sits on one line: the capitals of "100%" and
        // of "Drag Me" are centred in their pills as drawn.
        let zoomText = try XCTUnwrap(bottom.zoomPill.body.frames().first)
        let dragText = try XCTUnwrap(bottom.dragPill.body.frames().dropFirst().first)
        for (view, text) in [(bottom.zoomPill.body as NSView, zoomText), (bottom.dragPill.body, dragText)] {
            let rows = try inkRows(of: view, columns: text.minX...(text.minX + 6))
            XCTAssertEqual((rows.lowerBound + rows.upperBound) / 2, view.bounds.height / 2, accuracy: 0.5,
                           "\(view): capitals centred, ink \(rows)")
        }
        let arrow = try XCTUnwrap(bar.strip.segment(for: .arrow))
        let layer = try XCTUnwrap(arrow.layer)
        let (w, h) = (Int(arrow.bounds.width), Int(arrow.bounds.height))
        let context = try XCTUnwrap(CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                              space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        layer.render(in: context)
        let bytes = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
        let i = (h / 2 * w + 5) * 4
        let accent = try XCTUnwrap(NSColor.controlAccentColor.usingColorSpace(.sRGB))
        XCTAssertEqual(CGFloat(bytes[i]) / 255, accent.redComponent, accuracy: 0.1, "accent at the capsule's left")
        XCTAssertEqual(CGFloat(bytes[i + 1]) / 255, accent.greenComponent, accuracy: 0.1)
        XCTAssertEqual(CGFloat(bytes[i + 2]) / 255, accent.blueComponent, accuracy: 0.1)
    }

    /// The vertical extent, in points from the bottom or the top (the
    /// question asked of it is symmetric), of what `view`'s displayed layer
    /// shows in `columns`.
    private func inkRows(of view: NSView, columns: ClosedRange<CGFloat>) throws -> ClosedRange<CGFloat> {
        let layer = try XCTUnwrap(view.layer, "\(view) has a layer")
        let scale: CGFloat = 4
        let (w, h) = (Int(view.bounds.width * scale), Int(view.bounds.height * scale))
        let context = try XCTUnwrap(CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                              space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.scaleBy(x: scale, y: scale)
        layer.render(in: context)
        let bytes = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
        var rows: [Int] = []
        for y in 0..<h {
            let inked = (Int(columns.lowerBound * scale)..<min(w, Int(columns.upperBound * scale))).contains { x in
                bytes[(y * w + x) * 4 + 3] > 128
            }
            if inked { rows.append(y) }
        }
        let first = try XCTUnwrap(rows.first, "\(view) shows something in \(columns)")
        return CGFloat(first) / scale...CGFloat(rows.last! + 1) / scale
    }
}
