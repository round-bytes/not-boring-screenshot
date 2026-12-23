import AppKit
import XCTest
@testable import NotBoringScreenshot

/// Renders of the editor's bars and window to PNG, for a look by eye.
/// Skipped unless NBS_SNAPSHOT_DIR is set. Live materials cannot be drawn
/// into a bitmap, so these use the drawn plates (the macOS 14 and 15 look).
@MainActor
final class EditorChromeSnapshotTests: XCTestCase {
    private var dir: URL!
    private var folder: URL!

    override func setUp() async throws {
        guard let path = ProcessInfo.processInfo.environment["NBS_SNAPSHOT_DIR"] else {
            throw XCTSkip("NBS_SNAPSHOT_DIR is not set")
        }
        dir = URL(fileURLWithPath: path)
        folder = try makeTempFolder("EditorChromeSnapshotTests")
        Glass.usesSystemMaterials = false
    }

    override func tearDown() async throws {
        Glass.usesSystemMaterials = true
        if let folder { try? FileManager.default.removeItem(at: folder) }
    }

    private static let appearances: [(String, NSAppearance.Name)] = [("light", .aqua), ("dark", .darkAqua)]

    /// Draws `view` in an off-screen window that is never ordered front.
    private func png(of view: NSView, appearance: NSAppearance.Name, name: String, prepare: () throws -> Void = {}) throws {
        let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -10_000, y: -10_000), size: view.frame.size),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: appearance)
        window.backgroundColor = .windowBackgroundColor
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        try prepare()
        let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: rep)
        try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: dir.appendingPathComponent(name))
        window.contentView = nil
    }

    func testRenderTopBar() throws {
        let tools: [(String, Tool)] = [("text", .text), ("arrow", .arrow), ("draw", .pencil), ("counter", .counter),
                                       ("spotlight", .spotlight), ("redaction", .redaction), ("move", .select),
                                       ("ellipse", .ellipse)]
        for (appearanceName, appearance) in Self.appearances {
            for (name, tool) in tools {
                let bar = EditorTopBar(frame: NSRect(x: 0, y: 0, width: 1200, height: 52))
                bar.leadingInsetOverride = 91
                bar.update(EditorChromeTests.state(tool))
                try png(of: bar, appearance: appearance, name: "topbar-\(name)-\(appearanceName).png")
            }
            // Colour names on, and the window at its narrowest.
            let named = EditorTopBar(frame: NSRect(x: 0, y: 0, width: 1200, height: 52))
            named.leadingInsetOverride = 91
            named.update(EditorChromeTests.state(.arrow, colorNames: true))
            try png(of: named, appearance: appearance, name: "topbar-arrow-names-\(appearanceName).png")
            for (name, tool) in [("text", Tool.text), ("spotlight", .spotlight)] {
                let narrow = EditorTopBar(frame: NSRect(x: 0, y: 0, width: 640, height: 52))
                narrow.leadingInsetOverride = 91
                narrow.update(EditorChromeTests.state(tool))
                try png(of: narrow, appearance: appearance, name: "topbar-\(name)-640-\(appearanceName).png")
            }
        }
    }

    /// The pointer over Save As, the Rectangle segment and the Crop button,
    /// and Done held down: each at its final look.
    func testRenderPointerStates() throws {
        let entered = try XCTUnwrap(NSEvent.enterExitEvent(with: .mouseEntered, location: .zero, modifierFlags: [], timestamp: 0,
                                                           windowNumber: 0, context: nil, eventNumber: 0, trackingNumber: 0,
                                                           userData: nil))
        for (appearanceName, appearance) in Self.appearances {
            let bar = EditorTopBar(frame: NSRect(x: 0, y: 0, width: 1200, height: 52))
            bar.leadingInsetOverride = 91
            bar.update(EditorChromeTests.state(.arrow))
            let hovered: [ChromeButton] = [bar.saveAsButton.body, try XCTUnwrap(bar.strip.segment(for: .rectangle)),
                                           try XCTUnwrap(bar.panelButtons[.crop]).body]
            try png(of: bar, appearance: appearance, name: "topbar-pointer-\(appearanceName).png") {
                for button in hovered { button.mouseEntered(with: entered) }
                bar.doneButton.body.isHighlighted = true
                XCTAssertTrue(hovered.allSatisfy(\.isHovered))
            }
        }
    }

    /// Crop mode's state as the controller makes it.
    static func cropState(aspect: CropAspect = .freeform, custom: Bool = false, width: UInt32 = 890, height: UInt32 = 572,
                          canRevert: Bool = false) -> EditorChromeState {
        var state = EditorChromeTests.state(.crop, lit: [.crop])
        state.crop = CropChromeState(aspect: aspect, isCustom: custom, width: width, height: height, snapping: true,
                                     canRevert: canRevert, finalWidth: 890, finalHeight: 572)
        return state
    }

    func testRenderCropBars() throws {
        for (appearanceName, appearance) in Self.appearances {
            let states: [(String, EditorChromeState)] = [("", Self.cropState()),
                                                         ("-ratio", Self.cropState(aspect: .ratio(w: 16, h: 9), canRevert: true)),
                                                         ("-custom", Self.cropState(aspect: .ratio(w: 5, h: 4), custom: true, width: 5,
                                                                                    height: 4))]
            for (name, state) in states {
                for width in [1200, 640] as [CGFloat] {
                    let bar = EditorTopBar(frame: NSRect(x: 0, y: 0, width: width, height: 52))
                    bar.leadingInsetOverride = 91
                    bar.update(state)
                    let size = width == 640 ? "-640" : ""
                    try png(of: bar, appearance: appearance, name: "topbar-crop\(name)\(size)-\(appearanceName).png")
                    let bottom = EditorBottomBar(frame: NSRect(x: 0, y: 0, width: width == 640 ? 640 : 1100, height: 52))
                    bottom.update(zoomPercent: 100, showsUpload: false)
                    bottom.update(crop: state.crop)
                    try png(of: bottom, appearance: appearance, name: "bottombar-crop\(name)\(size)-\(appearanceName).png")
                }
            }
        }
    }

    func testRenderColorPopover() throws {
        for (appearanceName, appearance) in Self.appearances {
            for names in [false, true] {
                let palette = ColorPaletteView(current: EditorPalette.presets[4].ffi, showsNames: names)
                palette.frame.size = palette.fittingSize
                // The popover's own background, which the palette sits on.
                let backdrop = Backdrop(frame: palette.frame)
                backdrop.addSubview(palette)
                try png(of: backdrop, appearance: appearance, name: "palette\(names ? "-names" : "")-\(appearanceName).png")
            }
        }
    }

    func testRenderBottomBar() throws {
        for (appearanceName, appearance) in Self.appearances {
            for (name, width, upload) in [("", 1100, false), ("-upload", 1100, true), ("-640", 640, false)] as [(String, CGFloat, Bool)] {
                let bar = EditorBottomBar(frame: NSRect(x: 0, y: 0, width: width, height: 52))
                bar.update(zoomPercent: 100, showsUpload: upload)
                try png(of: bar, appearance: appearance, name: "bottombar\(name)-\(appearanceName).png")
            }
        }
    }

    /// A made-up capture: a window with a title row, lines of text and a
    /// chart, so annotations have something to sit on.
    static func sampleCapture(width: Int = 640, height: Int = 400) -> CGImage {
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let (w, h) = (CGFloat(width), CGFloat(height))
        context.setFillColor(CGColor(srgbRed: 0.93, green: 0.94, blue: 0.96, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: w, height: h))
        context.setFillColor(CGColor(srgbRed: 0.86, green: 0.87, blue: 0.9, alpha: 1))
        context.fill(CGRect(x: 0, y: h - 44, width: w, height: 44))
        for (i, color) in [(0.98, 0.37, 0.34), (0.99, 0.74, 0.18), (0.16, 0.78, 0.25)].enumerated() {
            context.setFillColor(CGColor(srgbRed: color.0, green: color.1, blue: color.2, alpha: 1))
            context.fillEllipse(in: CGRect(x: 16 + CGFloat(i) * 20, y: h - 29, width: 12, height: 12))
        }
        context.setFillColor(CGColor(srgbRed: 0.35, green: 0.37, blue: 0.42, alpha: 1))
        for (i, length) in [0.62, 0.8, 0.55, 0.74, 0.4].enumerated() {
            context.fill(CGRect(x: 32, y: h - 90 - CGFloat(i) * 26, width: (w * 0.5 - 32) * length, height: 10))
        }
        let bars: [(CGFloat, (CGFloat, CGFloat, CGFloat))] = [(0.45, (0.2, 0.5, 0.95)), (0.7, (0.2, 0.5, 0.95)),
                                                                (0.35, (0.55, 0.36, 0.96)), (0.9, (0.2, 0.5, 0.95)),
                                                                (0.6, (0.55, 0.36, 0.96))]
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: w * 0.55, y: 40, width: w * 0.4, height: h - 120))
        for (i, bar) in bars.enumerated() {
            context.setFillColor(CGColor(srgbRed: bar.1.0, green: bar.1.1, blue: bar.1.2, alpha: 1))
            let slot = (w * 0.4 - 32) / CGFloat(bars.count)
            context.fill(CGRect(x: w * 0.55 + 16 + CGFloat(i) * slot + 6, y: 56, width: slot - 12, height: (h - 160) * bar.0))
        }
        context.setFillColor(CGColor(srgbRed: 0.35, green: 0.37, blue: 0.42, alpha: 0.5))
        for i in 0..<4 { context.fill(CGRect(x: 32, y: 60 + CGFloat(i) * 22, width: w * 0.42 - 32, height: 8)) }
        return context.makeImage()!
    }

    /// The whole window, title bar and traffic lights included, on a
    /// sample capture at 100%, with an annotation of the tool chosen.
    func testRenderWindowChrome() throws {
        let file = folder.appendingPathComponent("capture.png")
        try ImageFileWriter.writePNG(Self.sampleCapture(), scale: 1, to: file)
        let capture = Capture(id: UUID(), fileURL: file, pixelSize: CGSize(width: 640, height: 400), scale: 1, kind: .area,
                              screenRect: nil, displayID: CGMainDisplayID(), createdAt: Date(), savedURL: nil)
        let none = Modifiers(shift: false, option: false, command: false)
        func point(_ x: Float, _ y: Float) -> FfiPoint { FfiPoint(x: x, y: y) }
        func drag(_ editor: Editor, _ a: FfiPoint, _ b: FfiPoint) {
            _ = editor.pointerDown(p: a, m: none, zoom: 1, clickCount: 1)
            _ = editor.pointerDrag(p: b, m: none, zoom: 1)
            _ = editor.pointerUp(p: b, m: none, zoom: 1)
        }
        let scenes: [(String, (EditorWindowController) -> Void)] = [
            ("move", { c in
                c.perform(.toolRectangle)
                drag(c.editor, point(24, 64), point(300, 196))
                c.perform(.toolMove)
            }),
            ("text", { c in
                c.perform(.toolText)
                _ = c.editor.commitText(id: nil, origin: point(40, 214), text: "Ship it")
                c.perform(.toolText)
            }),
            ("arrow", { c in
                c.perform(.toolArrow)
                drag(c.editor, point(320, 60), point(470, 160))
            }),
            ("spotlight", { c in
                c.perform(.toolSpotlight)
                drag(c.editor, point(352, 60), point(616, 360))
                _ = c.editor.clearSelection()
            }),
            ("counter", { c in
                c.perform(.toolCounter)
                for (x, y) in [(20, 80), (20, 132), (20, 184)] as [(Float, Float)] {
                    _ = c.editor.pointerDown(p: point(x, y), m: none, zoom: 1, clickCount: 1)
                    _ = c.editor.pointerUp(p: point(x, y), m: none, zoom: 1)
                }
            }),
            // Crop mode as it opens: the frame is the whole image.
            ("crop-whole", { c in c.topBarTogglePanel(.crop) }),
            ("crop", { c in
                c.topBarTogglePanel(.crop)
                c.cropTyped(420, in: .width)
                c.cropTyped(260, in: .height)
                drag(c.editor, point(200, 120), point(300, 190))
            }),
        ]
        for (appearanceName, appearance) in Self.appearances {
            for (name, scene) in scenes {
                let controller = try EditorWindowController(capture: capture, registry: EditorRegistry(), host: nil)
                defer { controller.close() }
                let window = try XCTUnwrap(controller.window)
                window.appearance = NSAppearance(named: appearance)
                window.setFrame(NSRect(x: 0, y: 0, width: 1100, height: 720), display: false)
                scene(controller)
                controller.canvasDidChange(controller.canvas)
                try renderWindow(window, canvas: controller.canvas, name: "window-\(name)-\(appearanceName).png")
            }
        }
    }

    /// The whole window over a stage: gradient 3 with padding, corners and
    /// a shadow; crop mode reaching past the capture; a turned capture. At
    /// the opening size and the smallest, light and dark.
    func testRenderCanvasWithBackground() throws {
        let file = folder.appendingPathComponent("stage.png")
        try ImageFileWriter.writePNG(Self.sampleCapture(), scale: 1, to: file)
        let capture = Capture(id: UUID(), fileURL: file, pixelSize: CGSize(width: 640, height: 400), scale: 1, kind: .area,
                              screenRect: nil, displayID: CGMainDisplayID(), createdAt: Date(), savedURL: nil)
        let none = Modifiers(shift: false, option: false, command: false)
        let scenes: [(String, (EditorWindowController) -> Void)] = [
            ("background", { c in
                _ = c.editor.setBackground(background: defaultBackground())
                c.perform(.toolArrow)
                _ = c.editor.pointerDown(p: FfiPoint(x: 330, y: 70), m: none, zoom: 1, clickCount: 1)
                _ = c.editor.pointerDrag(p: FfiPoint(x: 480, y: 170), m: none, zoom: 1)
                _ = c.editor.pointerUp(p: FfiPoint(x: 480, y: 170), m: none, zoom: 1)
            }),
            ("crop-outward", { c in
                _ = c.editor.setBackground(background: defaultBackground())
                c.topBarTogglePanel(.crop)
                c.cropSetFill(EditorPalette.presets[4].ffi)
                c.cropTyped(820, in: .width)
            }),
            ("turned", { c in
                _ = c.editor.setBackground(background: defaultBackground())
                _ = c.editor.rotateLeft()
            }),
        ]
        for (appearanceName, appearance) in Self.appearances {
            for (name, scene) in scenes {
                for size in [NSSize(width: 1100, height: 720), EditorWindowController.minimumSize] {
                    let controller = try EditorWindowController(capture: capture, registry: EditorRegistry(), host: nil)
                    defer { controller.close() }
                    let window = try XCTUnwrap(controller.window)
                    window.appearance = NSAppearance(named: appearance)
                    window.setFrame(NSRect(origin: .zero, size: size), display: false)
                    scene(controller)
                    controller.canvasDidChange(controller.canvas)
                    let suffix = size.width == 1100 ? "" : "-\(Int(size.width))"
                    try renderWindow(window, canvas: controller.canvas, name: "window-stage-\(name)\(suffix)-\(appearanceName).png")
                }
            }
        }
    }

    /// The Background panel open beside the canvas: the whole window at the
    /// opening size and the smallest, and the panel alone scrolled to its
    /// top and its bottom; light and dark.
    func testRenderBackgroundPanel() throws {
        let file = folder.appendingPathComponent("panel.png")
        try ImageFileWriter.writePNG(Self.sampleCapture(), scale: 1, to: file)
        let desktop = folder.appendingPathComponent("desktop.png")
        try ImageFileWriter.writePNG(Self.sampleCapture(), scale: 1, to: desktop)
        let capture = Capture(id: UUID(), fileURL: file, pixelSize: CGSize(width: 640, height: 400), scale: 1, kind: .area,
                              screenRect: nil, displayID: CGMainDisplayID(), createdAt: Date(), savedURL: nil)
        let wallpaper = FakeWallpaper()
        wallpaper.desktopURL = desktop
        for (appearanceName, appearance) in Self.appearances {
            for size in [NSSize(width: 1100, height: 720), EditorWindowController.minimumSize] {
                let store = BackgroundStore(directory: nil, settings: nil)
                let controller = try EditorWindowController(capture: capture, registry: EditorRegistry(), host: nil,
                                                            backgrounds: store, wallpaper: wallpaper)
                defer { controller.close() }
                let window = try XCTUnwrap(controller.window)
                window.appearance = NSAppearance(named: appearance)
                window.setFrame(NSRect(origin: .zero, size: size), display: false)
                controller.openBackgroundPanel()
                controller.canvasDidChange(controller.canvas)
                let suffix = size.width == 1100 ? "" : "-\(Int(size.width))"
                try renderWindow(window, canvas: controller.canvas, name: "window-background\(suffix)-\(appearanceName).png")
                guard size.width == 1100 else { continue }
                let panel = controller.backgroundPanel
                for bottom in [false, true] {
                    panel.scroll(toBottom: bottom)
                    let rep = try XCTUnwrap(panel.bitmapImageRepForCachingDisplay(in: panel.bounds))
                    panel.cacheDisplay(in: panel.bounds, to: rep)
                    let name = "background-panel-\(bottom ? "bottom" : "top")-\(appearanceName).png"
                    try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: dir.appendingPathComponent(name))
                }
            }
        }
    }

    /// The window with another screenshot added beside the capture: the
    /// top bar's three panel buttons, the image selected, the canvas grown;
    /// then with the Background panel open as well.
    func testRenderAddedScreenshot() throws {
        let file = folder.appendingPathComponent("main.png")
        try ImageFileWriter.writePNG(Self.sampleCapture(), scale: 1, to: file)
        let otherFile = folder.appendingPathComponent("other.png")
        try ImageFileWriter.writePNG(Self.sampleCapture(width: 360, height: 300), scale: 1, to: otherFile)
        let capture = Capture(id: UUID(), fileURL: file, pixelSize: CGSize(width: 640, height: 400), scale: 1, kind: .area,
                              screenRect: nil, displayID: CGMainDisplayID(), createdAt: Date(), savedURL: nil)
        let other = Capture(id: UUID(), fileURL: otherFile, pixelSize: CGSize(width: 360, height: 300), scale: 1, kind: .area,
                            screenRect: nil, displayID: CGMainDisplayID(), createdAt: Date(), savedURL: nil)
        for (appearanceName, appearance) in Self.appearances {
            for size in [NSSize(width: 1100, height: 720), EditorWindowController.minimumSize] {
                for panel in [false, true] {
                    let controller = try EditorWindowController(capture: capture, registry: EditorRegistry(), host: nil,
                                                                backgrounds: BackgroundStore(directory: nil, settings: nil))
                    defer { controller.close() }
                    let window = try XCTUnwrap(controller.window)
                    window.appearance = NSAppearance(named: appearance)
                    window.setFrame(NSRect(origin: .zero, size: size), display: false)
                    controller.addScreenshot(other)
                    XCTAssertEqual(controller.editor.selectedShapeKind(), .image)
                    if panel { controller.openBackgroundPanel() }
                    controller.canvasDidChange(controller.canvas)
                    XCTAssertEqual(controller.topBar.visiblePanels, [.crop, .addScreenshot, .background])
                    let suffix = (panel ? "-panel" : "") + (size.width == 1100 ? "" : "-\(Int(size.width))")
                    try renderWindow(window, canvas: controller.canvas, name: "window-added-screenshot\(suffix)-\(appearanceName).png")
                }
            }
        }
    }

    /// The Image Size sheet's content, with a size allowed and one refused.
    func testRenderImageSizeSheet() throws {
        for (appearanceName, appearance) in Self.appearances {
            for refused in [false, true] {
                let sheet = ImageSizeSheet(fullWidth: 1280, fullHeight: 800, scale: 0.5)
                if refused { sheet.type("12", in: .width) }
                let content = try XCTUnwrap(sheet.window.contentView)
                sheet.window.contentView = nil
                content.frame = NSRect(origin: .zero, size: content.fittingSize)
                XCTAssertEqual(sheet.setButton.isEnabled, !refused)
                // The sheet's own background, which the content sits on.
                let backdrop = Backdrop(frame: content.frame)
                backdrop.addSubview(content)
                try png(of: backdrop, appearance: appearance, name: "image-size-sheet\(refused ? "-refused" : "")-\(appearanceName).png")
            }
        }
    }

    /// The window's frame view (title bar, traffic lights, content) drawn
    /// to PNG.
    private func renderWindow(_ window: NSWindow, canvas: CanvasView, name: String) throws {
        let frameView = try XCTUnwrap(window.contentView?.superview)
        frameView.layoutSubtreeIfNeeded()
        window.contentView?.layoutSubtreeIfNeeded()
        canvas.fitToWindow()
        canvas.updateLayer()
        let rep = try XCTUnwrap(frameView.bitmapImageRepForCachingDisplay(in: frameView.bounds))
        frameView.cacheDisplay(in: frameView.bounds, to: rep)
        try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: dir.appendingPathComponent(name))
    }
}

/// A plain window-coloured backdrop for a render.
private final class Backdrop: NSView {
    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        bounds.fill()
    }
}
