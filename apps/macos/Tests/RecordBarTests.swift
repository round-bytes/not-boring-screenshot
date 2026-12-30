import AppKit
import XCTest
@testable import NotBoringScreenshot

/// The record bar: a grid of options above a list of the two ways to record,
/// with the real overlay and panels (never shown under tests).
@MainActor
final class RecordBarTests: XCTestCase {
    private var suiteName: String!
    private var settings: AppSettings!
    private var shortcuts: RecordingShortcutStore!
    private var overlay: SelectionOverlayController!
    private var microphones: FakeMicrophones!
    private var cameras: FakeCameras!
    private var chooser: RecordChooser!
    private let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
    private let selection = CGRect(x: 200, y: 200, width: 800, height: 600)

    override func setUp() async throws {
        suiteName = "RecordBarTests.\(UUID().uuidString)"
        settings = AppSettings(defaults: UserDefaults(suiteName: suiteName)!)
        shortcuts = RecordingShortcutStore(defaults: settings.userDefaults, isCloudAvailable: false)
        overlay = SelectionOverlayController(screens: { [] }, cancelKey: FakeCancelKey())
        microphones = FakeMicrophones(); cameras = FakeCameras()
        chooser = RecordChooser(overlay: overlay, settings: settings, shortcuts: shortcuts, inputs: .fake(microphones: microphones, cameras: cameras))
    }

    override func tearDown() async throws {
        Glass.usesSystemMaterials = true
        UserDefaults().removePersistentDomain(forName: suiteName)
    }

    private var bar: RecordBar { chooser.bar }
    private var grid: RecordOptionsPanel { bar.optionsPanel }

    /// Opens the choice on `selection`, runs `body` while it is up, and leaves.
    private func open(_ body: () async throws -> Void) async throws {
        let task = Task { await chooser.choose(from: (selection, 1, screen)) }
        // The overlay keeps the last selection after a choice ends: wait for a new one.
        for _ in 0..<100 where !(overlay.isSelecting && overlay.isAdjusting) { await Task.yield() }
        guard overlay.isSelecting && overlay.isAdjusting else {
            task.cancel()
            return XCTFail("nothing to choose with")
        }
        try await body()
        overlay.cancel()
        _ = await task.value
    }

    private func settle() async { for _ in 0..<50 { await Task.yield() } }

    /// Where `view` is in its panel's content.
    private func place(_ view: NSView) -> CGRect { view.convert(view.bounds, to: nil) }

    private func titles(_ menu: NSMenu) -> [String] { menu.items.map { $0.isSeparatorItem ? "-" : $0.title } }

    func testTheStackIsTwoPanelsOfOneWidth() async throws {
        XCTAssertEqual(RecordBar.size, CGSize(width: 255, height: 164 + 10))
        for materials in [true, false] {
            Glass.usesSystemMaterials = materials
            let bar = RecordBar()
            XCTAssertTrue(bar.panels.first === bar.optionsPanel); XCTAssertTrue(bar.panels.last === bar.listPanel)
            XCTAssertEqual(bar.panels.count, 2)
            for panel in bar.panels {
                panel.contentView?.layoutSubtreeIfNeeded()
                XCTAssertEqual(panel.frame.size, CGSize(width: 255, height: 82), "materials \(materials)")
                XCTAssertEqual(panel.contentView?.frame.size, CGSize(width: 255, height: 82), "materials \(materials)")
            }
            XCTAssertEqual(place(bar.listPanel.recordGIF), CGRect(x: 0, y: 41, width: 255, height: 41), "above, materials \(materials)")
            XCTAssertEqual(place(bar.listPanel.record), CGRect(x: 0, y: 0, width: 255, height: 41), "materials \(materials)")
        }
        Glass.usesSystemMaterials = true
        // Placed together: the grid above, the list under it, one gap apart.
        try await open {
            let options = grid.frame, list = bar.listPanel.frame
            XCTAssertEqual(options.minX, list.minX); XCTAssertEqual(options.minY - list.maxY, ChromeDrawing.recordPanelsBetween)
            XCTAssertEqual(options.union(list).midX, selection.midX, accuracy: 0.5, "in the middle of a large selection")
            XCTAssertEqual(options.union(list).midY, selection.midY, accuracy: 0.5)
            XCTAssertEqual(overlay.panelFrames(), [options, list], "clicks on either are not the selection's")
        }
    }

    func testTheGridHasFiveEqualToggleCellsInOrder() {
        for materials in [true, false] {
            Glass.usesSystemMaterials = materials
            let grid = RecordOptionsPanel()
            grid.contentView?.layoutSubtreeIfNeeded()
            let toggles = [grid.microphone, grid.computerAudio, grid.camera, grid.clicks, grid.keystrokes]
            XCTAssertEqual(toggles.map(place), [0, 51, 102, 153, 204].map { CGRect(x: $0, y: 0, width: 51, height: 41) }, "materials \(materials)")
            XCTAssertEqual(toggles.map(\.toolTip), ["Microphone: Off", "Computer Audio: Off", "Camera: Off", "Clicks: Off", "Keystrokes: Off"])
            XCTAssertEqual(place(grid.options), CGRect(x: 0, y: 41, width: 51, height: 41), "the options at the left")
            XCTAssertEqual(place(grid.sizeControls.aspect), CGRect(x: 204, y: 41, width: 51, height: 41), "the aspect at the right")
            // The size between them, centred in the 153 points left.
            var size = [grid.sizeControls.width, grid.sizeControls.height, grid.sizeControls.expand].map(place)
            // What is seen of the last is its square.
            size[2] = size[2].insetBy(dx: (size[2].width - ChromeDrawing.sizeBoxSide) / 2, dy: (size[2].height - ChromeDrawing.sizeBoxSide) / 2)
            let group = size.dropFirst().reduce(size[0]) { $0.union($1) }
            XCTAssertEqual(group.midX, 127.5, accuracy: 0.5); XCTAssertEqual(group.midY, 61.5, accuracy: 0.5)
            XCTAssertGreaterThan(group.minX, 51); XCTAssertLessThan(group.maxX, 204)
            XCTAssertLessThan(size[0].maxX, size[1].minX, "width, then height"); XCTAssertLessThan(size[1].maxX, size[2].minX, "then expand")
        }
    }

    /// The whole-screen glyph is small, in its square, in both panels.
    func testTheWholeScreenGlyphFitsItsSquare() throws {
        for (style, place) in [(SizeControls.Style.cell, Icon.Place.boxed), (.row, .boxed)] {
            guard case .image(let glyph)? = SizeControls(style: style).expand.body.parts.first else {
                return XCTFail("\(style) has no glyph")
            }
            XCTAssertEqual(glyph.size, try XCTUnwrap(Icon.image(.expand, "", for: place)).size, "\(style)")
        }
        XCTAssertNotEqual(Icon.image(.expand, "", for: ChromeDrawing.recordCellGlyph)?.size, Icon.image(.expand, "", for: .toolbar)?.size)
    }

    /// A tinted glyph is drawn in its tint and nothing else: a half-clear
    /// tint over white is lighter than the opaque colour, as an "off" toggle
    /// (`secondaryLabelColor`) is dimmer than the rest of the bar.
    func testATintedGlyphIsDrawnInItsTintAlone() throws {
        let glyph = NSImage(size: NSSize(width: 10, height: 10), flipped: false) { rect in
            NSColor.black.setFill()
            rect.fill()
            return true
        }
        glyph.isTemplate = true
        func drawn(_ tint: NSColor) throws -> CGFloat {
            let rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 10, pixelsHigh: 10, bitsPerSample: 8, samplesPerPixel: 4,
                                                     hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
            NSGraphicsContext.saveGraphicsState()
            defer { NSGraphicsContext.restoreGraphicsState() }
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            NSColor.white.setFill()
            NSRect(x: 0, y: 0, width: 10, height: 10).fill()
            ChromeDrawing.draw(glyph, in: NSRect(x: 0, y: 0, width: 10, height: 10), tint: tint)
            NSGraphicsContext.current?.flushGraphics()
            return try XCTUnwrap(rep.colorAt(x: 5, y: 5)?.usingColorSpace(.deviceGray)).whiteComponent
        }
        let opaque = try drawn(.black), half = try drawn(NSColor.black.withAlphaComponent(0.5))
        XCTAssertEqual(opaque, 0, accuracy: 0.02)
        XCTAssertEqual(half, 0.5, accuracy: 0.05, "the tint's own strength, not the glyph's black under it")
        XCTAssertGreaterThan(half, opaque + 0.3)
        // As the bar has them: off is dimmer than on, and than an untoggled glyph.
        let aqua = try XCTUnwrap(NSAppearance(named: .aqua))
        var off: CGFloat?, untoggled: CGFloat?
        aqua.performAsCurrentDrawingAppearance {
            off = try? drawn(.secondaryLabelColor)
            untoggled = try? drawn(.labelColor)
        }
        let (dim, full) = (try XCTUnwrap(off), try XCTUnwrap(untoggled))
        XCTAssertGreaterThan(dim, full + 0.2, "off \(dim), untoggled \(full)")
    }

    func testATogglesTooltipAndValueFollowItsState() {
        let toggle = RecordOptionsPanel().microphone
        XCTAssertEqual(toggle.accessibilityRole(), .checkBox); XCTAssertEqual(toggle.accessibilityLabel(), "Microphone")
        XCTAssertTrue(toggle.worksWhileInactive)
        toggle.isOn = true
        XCTAssertEqual(toggle.toolTip, "Microphone: On"); XCTAssertEqual(toggle.accessibilityValue() as? Int, 1)
        toggle.isOn = false
        XCTAssertEqual(toggle.toolTip, "Microphone: Off"); XCTAssertEqual(toggle.accessibilityValue() as? Int, 0)
    }

    func testTheListRowsShowWhatTheShortcutStoreSays() async throws {
        let list = bar.listPanel
        try await open {
            XCTAssertNotNil(shortcuts.shortcut(for: .startVideo)); XCTAssertNotNil(shortcuts.shortcut(for: .startGIF))
            XCTAssertEqual(list.record.key, shortcuts.shortcut(for: .startVideo)?.displayString)
            XCTAssertEqual(list.recordGIF.key, shortcuts.shortcut(for: .startGIF)?.displayString)
            XCTAssertEqual(list.record.toolTip, "Record Video (\(shortcuts.shortcut(for: .startVideo)?.displayString ?? ""))")
            XCTAssertEqual(list.record.accessibilityLabel(), "Record Video"); XCTAssertEqual(list.recordGIF.accessibilityLabel(), "Record GIF")
            XCTAssertTrue(list.record.worksWhileInactive); XCTAssertTrue(list.recordGIF.worksWhileInactive)
            // Spoken too, not only in the tooltip.
            XCTAssertEqual(list.recordGIF.accessibilityHelp(), shortcuts.shortcut(for: .startGIF)?.displayString)
            // Drawn with the modifier set apart from its key; a key alone as it is.
            XCTAssertEqual(list.recordGIF.shownKey, "⌥" + ChromeDrawing.shortcutKeyGap + "↩"); XCTAssertEqual(list.record.shownKey, "↩")
        }
        shortcuts.set(nil, for: .startGIF)
        try await open {
            XCTAssertNil(list.recordGIF.key, "a cleared shortcut shows nothing"); XCTAssertEqual(list.recordGIF.toolTip, "Record GIF")
            XCTAssertNil(list.recordGIF.accessibilityHelp()); XCTAssertNil(list.recordGIF.shownKey)
        }
        shortcuts.set(LocalShortcut(key: "g", modifiers: .command), for: .startGIF)
        try await open { XCTAssertEqual(list.recordGIF.key, shortcuts.shortcut(for: .startGIF)?.displayString) }
        XCTAssertEqual(list.recordGIF.key, "⌘G"); XCTAssertEqual(list.recordGIF.shownKey, "⌘" + ChromeDrawing.shortcutKeyGap + "G")
    }

    /// A panel gives its first field the keyboard: the size shown there must
    /// still follow the selection, and not be put back as if it were typed.
    func testAFieldThatOnlyHasTheKeyboardFollowsTheSelection() throws {
        let controls = SizeControls(style: .row), window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 200, height: 60), styleMask: .titled, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        controls.width.frame = CGRect(x: 0, y: 0, width: 72, height: 28)
        window.contentView?.addSubview(controls.width)
        var sizes: [Int?] = []
        controls.onSize = { width, _ in sizes.append(width) }
        controls.show(CGSize(width: 882, height: 600), aspect: .freeform)
        XCTAssertTrue(window.makeFirstResponder(controls.width.field))
        XCTAssertTrue(controls.width.isEditing)

        controls.show(CGSize(width: 964, height: 600), aspect: .freeform)
        XCTAssertEqual(controls.width.field.stringValue, "964")
        controls.endEditing()
        XCTAssertEqual(sizes, [], "nothing was typed")

        // What is typed is kept, and taken.
        XCTAssertTrue(window.makeFirstResponder(controls.width.field))
        let editor = try XCTUnwrap(controls.width.field.currentEditor() as? NSTextView)
        editor.selectAll(nil)
        editor.insertText("500", replacementRange: editor.selectedRange())
        controls.show(CGSize(width: 700, height: 600), aspect: .freeform)
        XCTAssertEqual(controls.width.field.stringValue, "500")
        controls.endEditing()
        XCTAssertEqual(sizes, [500])
    }

    func testAKeptShapeLightsTheCropGlyph() {
        let cell = SizeControls(style: .cell), row = SizeControls(style: .row)
        for lock in AspectLock.allCases {
            cell.show(CGSize(width: 640, height: 360), aspect: lock); row.show(CGSize(width: 640, height: 360), aspect: lock)
            XCTAssertEqual(cell.aspect.body.tint, lock == .freeform ? .secondaryLabelColor : .controlAccentColor, "\(lock): lit as a toggle that is on")
            XCTAssertEqual(cell.aspect.body.accessibilityValue() as? String, lock.title)
            XCTAssertEqual(row.aspect.body.tint, lock == .freeform ? .secondaryLabelColor : nil, "\(lock): the size panel shows the shape's name instead")
        }
    }

    func testAHoverDoesNotOutliveTheChoice() async throws {
        let event = try XCTUnwrap(NSApp.currentEvent ?? keyEvent("a"))
        try await open {
            bar.listPanel.record.mouseEntered(with: event); grid.microphone.mouseEntered(with: event)
            XCTAssertTrue(bar.listPanel.record.isHovered); XCTAssertTrue(grid.microphone.isHovered)
        }
        // Hidden with the pointer over them: no exit comes.
        XCTAssertFalse(bar.listPanel.record.isHovered); XCTAssertFalse(grid.microphone.isHovered)
        try await open { XCTAssertFalse(bar.listPanel.record.isHovered, "not lit when the bar comes back") }
    }

    func testTheOptionsMenuHoldsWhatHasNoCell() async throws {
        try await open {
            let menu = grid.options.menu()
            XCTAssertEqual(titles(menu), ["Record a Window", "-", "Show Cursor", "Dim Screen While Recording", "Show Countdown", "-",
                                          "Microphone", "Camera", "-", "Recording Settings…"])
            let window = try XCTUnwrap(menu.item(withTitle: "Record a Window"))
            let key = try XCTUnwrap(shortcuts.shortcut(for: .selectWindow))
            XCTAssertEqual(window.keyEquivalent, key.key); XCTAssertEqual(window.keyEquivalentModifierMask, key.modifiers)
            XCTAssertEqual(window.toolTip, "Hold ⌥ and click a window to record a GIF of it.")
            XCTAssertEqual(menu.item(withTitle: "Microphone")?.submenu.map(titles), ["System Default", "-", "Built-in Microphone", "USB Microphone"])
            XCTAssertEqual(menu.item(withTitle: "Camera")?.submenu.map(titles),
                           ["System Default", "-", "Built-in Camera", "USB Camera", "-", "Size", "Small", "Medium", "Large", "-", "Shape", "Circle", "Square", "Wide (16:9)"])
            XCTAssertEqual(grid.options.body.accessibilityRole(), .popUpButton); XCTAssertTrue(grid.options.body.worksWhileInactive)
        }
        shortcuts.set(nil, for: .selectWindow)
        try await open { XCTAssertEqual(grid.options.menu().item(withTitle: "Record a Window")?.keyEquivalent, "", "no key, none shown") }
    }

    func testTheOptionsMenuSwitchesAreTheSettings() async throws {
        let switches: [(String, ReferenceWritableKeyPath<AppSettings, Bool>)] = [
            ("Show Cursor", \.showCursorInRecordings), ("Dim Screen While Recording", \.dimScreenWhileRecording),
            ("Show Countdown", \.showRecordingCountdown),
        ]
        let settings: AppSettings = self.settings
        try await open {
            for (title, setting) in switches {
                for _ in 0..<2 {
                    let before = settings[keyPath: setting]
                    let item = try XCTUnwrap(grid.options.menu().item(withTitle: title) as? ActionMenuItem, title)
                    XCTAssertEqual(item.state, before ? .on : .off, title)
                    item.fire()
                    XCTAssertEqual(settings[keyPath: setting], !before, title)
                    XCTAssertEqual(grid.options.menu().item(withTitle: title)?.state, before ? .off : .on, title)
                }
            }
            XCTAssertTrue(overlay.isAdjusting, "the choice goes on")
        }
    }

    func testASecondaryClickOnTheMicrophoneOpensItsDevices() async throws {
        var opened: [(menu: NSMenu, at: NSView)] = []
        chooser.popUp = { opened.append(($0, $1)) }
        try await open {
            for toggle in [grid.computerAudio, grid.clicks, grid.keystrokes] { XCTAssertNil(toggle.onSecondaryPress, "nothing to choose") }
            XCTAssertNotNil(grid.microphone.onSecondaryPress)
            grid.microphone.onSecondaryPress?()
            XCTAssertEqual(opened.count, 1); XCTAssertTrue(opened.last?.at === grid.microphone, "at the cell")
            XCTAssertEqual(opened.last.map { titles($0.menu) }, ["System Default", "-", "Built-in Microphone", "USB Microphone"])
            grid.camera.onSecondaryPress?()
            XCTAssertTrue(opened.last?.at === grid.camera)
            XCTAssertEqual(opened.last.map { titles($0.menu) }, ["System Default", "-", "Built-in Camera", "USB Camera", "-", "Size", "Small", "Medium", "Large", "-", "Shape", "Circle", "Square", "Wide (16:9)"])
            // The right button and a Control-click both do it, and neither turns it on.
            let right = try XCTUnwrap(NSEvent.mouseEvent(with: .rightMouseDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                                                         context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            let control = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: .zero, modifierFlags: .control, timestamp: 0,
                                                           windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            grid.microphone.rightMouseDown(with: right)
            grid.microphone.mouseDown(with: control)
            XCTAssertEqual(opened.count, 4); XCTAssertTrue(opened.last?.at === grid.microphone)
            await settle()
            XCTAssertFalse(grid.microphone.isOn); XCTAssertFalse(settings.recordMicrophone)
        }
    }

    func testARefusedToggleGoesBackToOff() async throws {
        cameras.status = .denied
        var refused: [(RecordingPermission, PermissionRefusal)] = []
        chooser.onRefused = { refused.append(($0, $1)) }
        try await open {
            grid.camera.performClick(nil)
            await settle()
            XCTAssertFalse(grid.camera.isOn); XCTAssertFalse(settings.showCamera)
            XCTAssertEqual(refused.count, 1); XCTAssertEqual(refused.first?.0, .camera); XCTAssertEqual(refused.first?.1, .refused)
            XCTAssertEqual(grid.camera.toolTip, "Camera: Off")
        }
        XCTAssertEqual(cameras.requests, 0, "macOS had its answer")
    }

    func testRecordingSettingsEndsTheChoiceAndOpensTheTab() async throws {
        var opened = 0
        chooser.onOpenSettings = { [unowned self] in
            opened += 1
            XCTAssertFalse(overlay.isSelecting, "the overlay would cover them")
        }
        let task = Task { await chooser.choose(from: (selection, 1, screen)) }
        for _ in 0..<100 where !overlay.isAdjusting { await Task.yield() }
        try XCTUnwrap(grid.options.menu().item(withTitle: "Recording Settings…") as? ActionMenuItem).fire()
        let choice = await task.value
        XCTAssertNil(choice); XCTAssertEqual(opened, 1)
    }
}
