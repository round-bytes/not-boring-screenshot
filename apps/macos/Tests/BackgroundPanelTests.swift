import AppKit
import ImageIO
import XCTest
@testable import NotBoringScreenshot

/// The Background panel: its sections, what each click and drag does to
/// the document, presets, added images, the desktop picture and the
/// remembered open state. Built off screen.
@MainActor
final class BackgroundPanelTests: XCTestCase {
    private var folder: URL!
    private var suiteName: String!
    private var settings: AppSettings!

    override func setUp() async throws {
        folder = try makeTempFolder("BackgroundPanelTests")
        suiteName = "BackgroundPanelTests.\(UUID().uuidString)"
        settings = AppSettings(defaults: UserDefaults(suiteName: suiteName)!)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
        UserDefaults().removePersistentDomain(forName: suiteName)
    }

    private func makeStore(images: Bool = true) -> BackgroundStore {
        BackgroundStore(directory: images ? folder.appendingPathComponent("Backgrounds", isDirectory: true) : nil, settings: settings)
    }

    private func makeController(store: BackgroundStore? = nil, wallpaper: FakeWallpaper? = nil,
                                settings: AppSettings? = nil) throws -> EditorWindowController {
        let id = UUID()
        let file = folder.appendingPathComponent("\(id.uuidString).png")
        try ImageFileWriter.writePNG(makeTestImage(width: 400, height: 300), scale: 1, to: file)
        let capture = Capture(id: id, fileURL: file, pixelSize: CGSize(width: 400, height: 300), scale: 1, kind: .area,
                              screenRect: nil, displayID: CGMainDisplayID(), createdAt: Date(), savedURL: nil)
        let controller = try EditorWindowController(capture: capture, registry: EditorRegistry(), host: nil,
                                                    settings: settings ?? self.settings, backgrounds: store ?? makeStore(),
                                                    wallpaper: wallpaper)
        addTeardownBlock { controller.close() }
        controller.window?.setFrame(NSRect(x: 0, y: 0, width: 1100, height: 720), display: false)
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        controller.canvas.fitToWindow()
        return controller
    }

    private func writePNG(width: Int, height: Int, name: String) throws -> URL {
        let url = folder.appendingPathComponent(name)
        try ImageFileWriter.writePNG(makeTestImage(width: width, height: height), scale: 1, to: url)
        return url
    }

    private func fire(_ title: String, in menu: NSMenu) throws {
        let item = try XCTUnwrap(menu.items.first { $0.title == title } as? ActionMenuItem, title)
        item.fire()
    }

    // MARK: Sections

    func testPanelSectionsInOrder() throws {
        let controller = try makeController()
        controller.openBackgroundPanel()
        let panel = controller.backgroundPanel
        panel.layoutSubtreeIfNeeded()
        XCTAssertFalse(panel.isHidden)
        XCTAssertEqual(panel.frame.width, 250)
        XCTAssertEqual(controller.canvas.frame.minX, 250, "the canvas sits beside the panel")
        XCTAssertEqual(panel.sectionOrder, ["Presets", "None", "Gradients", "Wallpapers", "Blurred", "Plain color", "Padding",
                                            "Inset", "Shadow", "Corners", "Alignment", "Ratio"])
        // Twenty gradients, five to a row with even gaps, inside the panel.
        let grid = panel.gradientGrid
        XCTAssertEqual(grid.items.count, 20)
        let frames = (0..<20).map(grid.swatchFrame)
        XCTAssertEqual(Set(frames[0..<5].map(\.minY)).count, 1)
        XCTAssertEqual(frames[5].minY, frames[0].maxY + 11)
        let gaps = (1..<5).map { frames[$0].minX - frames[$0 - 1].maxX }
        XCTAssertEqual(Set(gaps), [11])
        XCTAssertEqual(frames[0].width, 35)
        XCTAssertLessThanOrEqual(frames[4].maxX + 4, 250, "the ring of the last column fits")
        XCTAssertEqual(panel.blurredGrid.items.count, 3)
        XCTAssertEqual(panel.colorDots.dots.count, 18)
        XCTAssertEqual(panel.colorDots.dots[8], .transparent)
        XCTAssertEqual(panel.colorDots.dots[17], .picker)
        // Shadow and Corners side by side, Inset with Auto-balance beside it.
        XCTAssertEqual(panel.shadowSlider.frame.minY, panel.cornersSlider.frame.minY)
        XCTAssertEqual(panel.insetSlider.frame.width, panel.shadowSlider.frame.width)
        XCTAssertEqual(panel.insetSlider.frame.minX, panel.shadowSlider.frame.minX)
        XCTAssertEqual(panel.autoBalanceBox.frame.minX, panel.cornersSlider.frame.minX, accuracy: 1, "the box itself lines up")
        // The sliders reach as far as the core takes them.
        XCTAssertEqual([panel.paddingSlider, panel.insetSlider, panel.cornersSlider, panel.shadowSlider].map(\.maxValue), [300, 100, 120, 1])
        // Show less keeps two rows.
        panel.showLessButton.performClick(nil)
        XCTAssertEqual(grid.shownCount, 10)
        XCTAssertEqual(panel.showLessButton.title, "Show more")
        panel.showLessButton.performClick(nil)
        XCTAssertEqual(grid.shownCount, 20)
    }

    func testBackgroundButtonAndKeyToggleThePanel() throws {
        let controller = try makeController()
        let button = try XCTUnwrap(controller.topBar.panelButtons[.background])
        XCTAssertFalse(button.isHidden)
        XCTAssertEqual(button.body.toolTip, "Background (B)")
        button.performClick()
        XCTAssertTrue(controller.isBackgroundPanelOpen)
        XCTAssertTrue(button.isLit)
        controller.backgroundPanel.gradientGrid.click(1)
        // Tools stay usable; the button stays lit.
        XCTAssertTrue(controller.perform(.toolArrow))
        XCTAssertEqual(controller.editor.tool(), .arrow)
        XCTAssertTrue(button.isLit)
        XCTAssertTrue(controller.perform(.backgroundTool))
        XCTAssertFalse(controller.isBackgroundPanelOpen)
        XCTAssertTrue(controller.backgroundPanel.isHidden)
        XCTAssertFalse(button.isLit)
        XCTAssertNotNil(controller.editor.stage().background, "closing keeps the background")
    }

    func testCroppingHidesThePanelUntilItEnds() throws {
        let controller = try makeController()
        controller.openBackgroundPanel()
        controller.topBarTogglePanel(.crop)
        XCTAssertTrue(controller.backgroundPanel.isHidden)
        XCTAssertEqual(controller.topBar.visiblePanels, [.crop])
        XCTAssertFalse(controller.perform(.backgroundTool), "B does nothing while cropping")
        controller.cropCancel()
        XCTAssertFalse(controller.backgroundPanel.isHidden)
        XCTAssertEqual(controller.topBar.panelButtons[.background]?.isLit, true)
    }

    // MARK: Clicks and drags

    func testClickingAGradientSetsItAndRingsIt() throws {
        let controller = try makeController()
        controller.openBackgroundPanel()
        let grid = controller.backgroundPanel.gradientGrid
        XCTAssertNil(grid.chosen, "opening the panel chooses nothing")
        grid.click(5)
        XCTAssertEqual(controller.editor.stage().background?.fill, .gradient(id: 5))
        XCTAssertEqual(grid.chosen, 5)
        controller.backgroundPanel.blurredGrid.click(2)
        XCTAssertEqual(controller.editor.stage().background?.fill, .blurred(tone: .dark))
        XCTAssertNil(grid.chosen)
        XCTAssertEqual(controller.backgroundPanel.blurredGrid.chosen, 2)
        controller.backgroundPanel.colorDots.click(8)
        XCTAssertEqual(controller.editor.stage().background?.fill, .transparent)
        controller.backgroundPanel.colorDots.click(2)
        XCTAssertEqual(controller.editor.stage().background?.fill, .color(color: FfiColor(r: 0xE2, g: 0x36, b: 0x44, a: 255)))
        XCTAssertEqual(controller.backgroundPanel.colorDots.chosen, 2)
        // Each click is one undo step.
        controller.undo(nil)
        controller.undo(nil)
        controller.undo(nil)
        XCTAssertEqual(controller.editor.stage().background?.fill, .gradient(id: 5))
        XCTAssertEqual(grid.chosen, 5)
        // Alignment and ratio.
        controller.backgroundPanel.alignmentGrid.click(0)
        XCTAssertEqual(controller.editor.stage().background?.alignment, FfiAlignment(h: .start, v: .start))
        try fire("16:9", in: controller.backgroundPanel.ratioMenu())
        XCTAssertEqual(controller.editor.stage().background?.ratio, .ratio(w: 16, h: 9))
        controller.backgroundPanel.autoBalanceBox.performClick(nil)
        XCTAssertEqual(controller.editor.stage().background?.autoBalance, true)
    }

    func testNoneRemovesTheBackground() throws {
        let controller = try makeController()
        controller.openBackgroundPanel()
        let panel = controller.backgroundPanel
        panel.gradientGrid.click(1)
        panel.paddingSlider.drag(through: [100])
        panel.noneButton.performClick()
        XCTAssertNil(controller.editor.stage().background)
        XCTAssertTrue(controller.isBackgroundPanelOpen, "the panel stays open")
        XCTAssertFalse(panel.isHidden)
        XCTAssertFalse(panel.noneRing.isHidden, "None is ringed")
        XCTAssertEqual([panel.paddingSlider, panel.shadowSlider, panel.cornersSlider].map(\.doubleValue), [0, 0, 0])
        XCTAssertEqual(panel.alignmentGrid.chosen, FfiAlignment(h: .center, v: .center))
        // A click brings one back, with the settings it had.
        panel.gradientGrid.click(2)
        XCTAssertEqual(controller.editor.stage().background?.fill, .gradient(id: 2))
        XCTAssertEqual(controller.editor.stage().background?.padding, 100)
        XCTAssertTrue(panel.noneRing.isHidden)
    }

    /// With no background the controls still work: a slider gives clear
    /// space and nothing else.
    func testASliderWithoutABackgroundGivesClearSpace() throws {
        let controller = try makeController()
        controller.openBackgroundPanel()
        XCTAssertNil(controller.editor.stage().background)
        let panel = controller.backgroundPanel
        XCTAssertTrue(panel.paddingSlider.isEnabled)
        panel.paddingSlider.drag(through: [20, 40])
        let background = try XCTUnwrap(controller.editor.stage().background)
        XCTAssertEqual(background.fill, .transparent)
        XCTAssertEqual([background.padding, background.inset, background.shadow, background.corners], [40, 0, 0, 0])
        controller.undo(nil)
        XCTAssertNil(controller.editor.stage().background, "one step back is none again")
    }

    /// A block in each of the nine frames, at the edge its name says.
    func testAlignmentBlocksSitWhereTheCardGoes() {
        let grid = AlignmentGrid(frame: NSRect(origin: .zero, size: AlignmentGrid.size))
        for index in 0..<9 {
            let frame = grid.buttonFrame(index), card = grid.cardFrame(index)
            XCTAssertTrue(grid.bounds.contains(frame))
            XCTAssertTrue(frame.contains(card), "\(index)")
            switch index % 3 {
            case 0: XCTAssertEqual(card.minX, frame.minX)
            case 1: XCTAssertEqual(card.midX, frame.midX)
            default: XCTAssertEqual(card.maxX, frame.maxX)
            }
        }
    }

    func testSliderDragIsBeginAdjustEnd() throws {
        let controller = try makeController()
        controller.openBackgroundPanel()
        let panel = controller.backgroundPanel
        panel.gradientGrid.click(3)
        panel.paddingSlider.drag(through: [10, 50, 90, 120])
        XCTAssertFalse(controller.isAdjustingBackground)
        XCTAssertEqual(controller.editor.stage().background?.padding, 120)
        controller.undo(nil)
        XCTAssertEqual(controller.editor.stage().background?.padding, 80, "the whole drag is one step")
        // A step from the keyboard is one step on its own.
        panel.cornersSlider.doubleValue = 30
        _ = panel.cornersSlider.sendAction(panel.cornersSlider.action, to: panel.cornersSlider.target)
        XCTAssertEqual(controller.editor.stage().background?.corners, 30)
        XCTAssertFalse(controller.isAdjustingBackground)
        controller.undo(nil)
        XCTAssertEqual(controller.editor.stage().background?.corners, 16)
        // A drag left open ends before anything else happens.
        controller.backgroundPanelBeganAdjusting()
        var b = try XCTUnwrap(controller.editor.stage().background)
        b.shadow = 1
        controller.backgroundPanelAdjusted(b)
        XCTAssertTrue(controller.isAdjustingBackground)
        controller.topBarTogglePanel(.crop)
        XCTAssertFalse(controller.isAdjustingBackground)
    }

    func testOpeningAppliesNothingAndAChoiceStartsFromLastUsedOrTheDefault() throws {
        let store = makeStore()
        let first = try makeController(store: store)
        XCTAssertNil(first.editor.stage().background)
        first.openBackgroundPanel()
        XCTAssertNil(first.editor.stage().background, "opening the panel leaves the picture alone")
        first.backgroundPanel.gradientGrid.click(3)
        XCTAssertEqual(first.editor.stage().background, defaultBackground())
        first.backgroundPanel.gradientGrid.click(7)
        first.backgroundPanel.shadowSlider.drag(through: [0.8])
        XCTAssertEqual(store.lastUsed?.fill, .gradient(id: 7))
        XCTAssertEqual(store.lastUsed?.shadow, 0.8)

        let second = try makeController(store: store)
        second.openBackgroundPanel()
        XCTAssertNil(second.editor.stage().background)
        second.backgroundPanel.gradientGrid.click(2)
        XCTAssertEqual(second.editor.stage().background?.fill, .gradient(id: 2))
        XCTAssertEqual(second.editor.stage().background?.shadow, 0.8)
        // A background already there stays as it is.
        let third = try makeController(store: store)
        var own = defaultBackground()
        own.fill = .gradient(id: 1)
        _ = third.editor.setBackground(background: own)
        third.openBackgroundPanel()
        XCTAssertEqual(third.editor.stage().background, own)
        // Stored in the settings, checked when read.
        XCTAssertEqual(makeStore().lastUsed?.fill, .gradient(id: 2))
        settings.backgroundLastUsed = #"{"fill":{"type":"gradient","id":200}}"#
        XCTAssertNil(makeStore().lastUsed)
    }

    // MARK: Presets

    func testPresetRoundTripAndDelete() throws {
        let store = makeStore()
        let controller = try makeController(store: store)
        controller.askPresetName = { $0("  Sunset  ") }
        controller.openBackgroundPanel()
        controller.backgroundPanel.gradientGrid.click(9)
        controller.backgroundPanel.addPresetButton.performClick()
        XCTAssertEqual(store.presets.map(\.name), ["Sunset"])
        XCTAssertEqual(store.presets.first?.background.fill, .gradient(id: 9))
        // Read back by another store from the same settings.
        let again = makeStore()
        XCTAssertEqual(again.presets, store.presets)
        // Choosing applies it.
        controller.backgroundPanel.gradientGrid.click(1)
        try fire("Sunset", in: controller.backgroundPanel.presetsMenu())
        XCTAssertEqual(controller.editor.stage().background?.fill, .gradient(id: 9))
        // Delete Preset.
        let delete = try XCTUnwrap(controller.backgroundPanel.presetsMenu().item(withTitle: "Delete Preset")?.submenu)
        try fire("Sunset", in: delete)
        XCTAssertEqual(store.presets, [])
        XCTAssertEqual(controller.backgroundPanel.presetsMenu().items.first?.title, "No Saved Presets")
        // A name too long or empty is refused with a message.
        var messages: [String] = []
        controller.showMessage = { messages.append($0) }
        controller.askPresetName = { $0(String(repeating: "x", count: 65)) }
        controller.backgroundPanel.addPresetButton.performClick()
        controller.askPresetName = { $0("   ") }
        controller.backgroundPanel.addPresetButton.performClick()
        XCTAssertEqual(messages.count, 2)
        XCTAssertEqual(store.presets, [])
    }

    func testHostileStoredPresetsAreLeftOut() throws {
        let good = #"{"id":"\#(UUID().uuidString)","name":"Good","background":"{\"fill\":{\"type\":\"gradient\",\"id\":4}}"}"#
        let hostile = [
            #"{"id":"\#(UUID().uuidString)","name":"Far","background":"{\"padding\":1e999}"}"#,
            #"{"id":"\#(UUID().uuidString)","name":"Big","background":"{\"fill\":{\"type\":\"gradient\",\"id\":200}}"}"#,
            #"{"id":"\#(UUID().uuidString)","name":"Path","background":"{\"fill\":{\"type\":\"image\",\"id\":\"../x\"}}"}"#,
            #"{"id":"\#(UUID().uuidString)","name":"Odd","background":"{\"fill\":{\"type\":\"video\"}}"}"#,
            #"{"id":"\#(UUID().uuidString)","name":"","background":"{}"}"#,
            #"{"id":"not a uuid","name":"Id","background":"{}"}"#,
            #"{"id":"\#(UUID().uuidString)","name":"\#(String(repeating: "n", count: 65))","background":"{}"}"#,
        ]
        settings.backgroundPresets = Data("[\(([good] + hostile).joined(separator: ","))]".utf8)
        XCTAssertEqual(makeStore().presets.map(\.name), ["Good"])
        settings.backgroundPresets = Data("not json".utf8)
        XCTAssertEqual(makeStore().presets, [])
    }

    func testPresetWithAMissingImageAppliesTransparent() throws {
        let store = makeStore()
        var b = defaultBackground()
        b.fill = .image(id: "\(UUID().uuidString).png")
        try store.savePreset(named: "Gone", b)
        let controller = try makeController(store: store)
        controller.openBackgroundPanel()
        let preset = try XCTUnwrap(store.presets.first)
        controller.backgroundPanelApplyPreset(preset)
        XCTAssertEqual(controller.editor.stage().background?.fill, .transparent)
        XCTAssertEqual(controller.editor.stage().background?.padding, b.padding)
    }

    // MARK: Images

    func testAddImageRejectsNonImagesAndReducesHugeOnes() throws {
        let store = makeStore()
        let text = folder.appendingPathComponent("fake.png")
        try Data("not a picture at all".utf8).write(to: text)
        XCTAssertThrowsError(try store.addImage(from: text)) { XCTAssertEqual($0 as? BackgroundStore.StoreError, .notAnImage) }
        let empty = folder.appendingPathComponent("empty.png")
        try Data().write(to: empty)
        XCTAssertThrowsError(try store.addImage(from: empty))
        XCTAssertEqual(store.addedImages, [])

        let huge = try writePNG(width: 12000, height: 8, name: "huge.png")
        let stored = try store.addImage(from: huge)
        XCTAssertEqual(store.addedImages.map(\.lastPathComponent), [stored.lastPathComponent])
        XCTAssertTrue(BackgroundStore.isStoredName(stored.lastPathComponent))
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(stored as CFURL, nil))
        let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        let width = try XCTUnwrap(properties[kCGImagePropertyPixelWidth] as? Int)
        XCTAssertLessThanOrEqual(width, BackgroundStore.maxImageSide)
        XCTAssertGreaterThan(width, 3000)

        // Through the panel: the new image becomes the fill, its pixels held.
        let controller = try makeController(store: store)
        var messages: [String] = []
        controller.showMessage = { messages.append($0) }
        let small = try writePNG(width: 64, height: 48, name: "small.png")
        controller.chooseBackgroundImage = { $0(small) }
        controller.openBackgroundPanel()
        let tile = controller.backgroundPanel.wallpaperGrid.items.count - 1
        controller.backgroundPanel.wallpaperGrid.click(tile)
        guard case .image(let id)? = controller.editor.stage().background?.fill else { return XCTFail("an image fill") }
        XCTAssertTrue(controller.editor.hasBackgroundImage(id: id))
        XCTAssertEqual(controller.backgroundPanel.wallpaperGrid.items.count, 3, "two added images and the tile")
        XCTAssertEqual(controller.backgroundPanel.wallpaperGrid.chosen, 1)
        // A file that is not an image is refused with a message.
        controller.chooseBackgroundImage = { $0(text) }
        controller.backgroundPanel.wallpaperGrid.click(controller.backgroundPanel.wallpaperGrid.items.count - 1)
        XCTAssertEqual(messages.count, 1)
        XCTAssertEqual(controller.editor.stage().background?.fill, .image(id: id))
        // Remove, from the right-click menu.
        let menu = try XCTUnwrap(controller.backgroundPanel.wallpaperGrid.removeMenu(for: 1))
        try fire("Remove", in: menu)
        XCTAssertEqual(store.addedImages.map(\.lastPathComponent), [stored.lastPathComponent])
        XCTAssertEqual(controller.backgroundPanel.wallpaperGrid.items.count, 2)
    }

    func testMissingDesktopPictureSkipsTheSwatch() throws {
        let wallpaper = FakeWallpaper()
        let controller = try makeController(store: makeStore(images: false), wallpaper: wallpaper)
        controller.openBackgroundPanel()
        let grid = controller.backgroundPanel.wallpaperGrid
        XCTAssertEqual(grid.items.count, 1, "the add tile only")
        for missing in [folder.appendingPathComponent("gone.heic"), folder.appendingPathComponent("text.jpg")] {
            if missing.pathExtension == "jpg" { try Data("nope".utf8).write(to: missing) }
            wallpaper.desktopURL = missing
            controller.backgroundPanel.gradientGrid.click(1)
            XCTAssertEqual(grid.items.count, 1, missing.lastPathComponent)
        }
        wallpaper.desktopURL = try writePNG(width: 320, height: 200, name: "desktop.png")
        controller.backgroundPanel.gradientGrid.click(2)
        XCTAssertEqual(grid.items.count, 2)
        XCTAssertEqual(controller.backgroundPanel.wallpapers.first?.id, "desktop")
        grid.click(0)
        XCTAssertEqual(controller.editor.stage().background?.fill, .image(id: "desktop"))
        XCTAssertTrue(controller.editor.hasBackgroundImage(id: "desktop"))
        XCTAssertNil(grid.removeMenu(for: 0), "the desktop picture cannot be removed")
    }

    // MARK: Settings

    func testRememberOpenSetting() throws {
        settings.backgroundRememberOpen = true
        let first = try makeController()
        XCTAssertFalse(first.isBackgroundPanelOpen)
        first.openBackgroundPanel()
        XCTAssertTrue(settings.backgroundPanelWasOpen)
        let second = try makeController()
        XCTAssertTrue(second.isBackgroundPanelOpen, "opens as it was left")
        XCTAssertFalse(second.backgroundPanel.isHidden)
        XCTAssertNil(second.editor.stage().background, "open, with nothing applied")
        second.closeBackgroundPanel()
        XCTAssertFalse(try makeController().isBackgroundPanelOpen)
        // Off: never opened by itself.
        first.closeBackgroundPanel()
        first.openBackgroundPanel()
        settings.backgroundRememberOpen = false
        XCTAssertFalse(try makeController().isBackgroundPanelOpen)
        // Stored.
        XCTAssertFalse(AppSettings(defaults: UserDefaults(suiteName: suiteName)!).backgroundRememberOpen)
        XCTAssertTrue(AppSettings(defaults: UserDefaults(suiteName: suiteName)!).backgroundPanelWasOpen)
    }
}
