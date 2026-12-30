import AppKit
import XCTest
@testable import NotBoringScreenshot

/// A capture as long as a scrolling capture gets, through everything that
/// takes captures.
@MainActor
final class LongCaptureTests: XCTestCase {
    /// Written once, the way the app writes a scrolling capture, border
    /// and all: it is large. Red from its top for 900 rows, then blue.
    private static var made: (folder: URL, capture: Capture)?
    private static let pixels = CGSize(width: 1200, height: Int(ScrollingSession.longest))

    private var tmp: URL!
    private var suiteName: String!
    private var settings: AppSettings!
    private var env: AppEnvironment!
    private var long: Capture!

    override func setUp() async throws {
        tmp = try makeTempFolder("LongCaptureTests")
        suiteName = "LongCaptureTests.\(UUID().uuidString)"
        settings = AppSettings(defaults: UserDefaults(suiteName: suiteName)!)
        settings.saveFolder = tmp
        env = AppEnvironment(settings: settings, permission: FakePermission(), inputs: .fake(), historyRoot: tmp.appendingPathComponent("History"),
                             captureRoot: tmp.appendingPathComponent("Captures"))
        env.pasteboard = makeTestPasteboard()
        env.quickAccess.schedule = { [scheduler = FakeScheduler()] in scheduler.schedule($0, $1) }
        if Self.made == nil { Self.made = try await make() }
        long = try XCTUnwrap(Self.made).capture
    }

    override func tearDown() async throws {
        env.quickAccess.closeAll()
        env.closeAllPinned()
        env = nil
        UserDefaults().removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: tmp)
    }

    override class func tearDown() {
        MainActor.assumeIsolated {
            if let made { try? FileManager.default.removeItem(at: made.folder) }
            made = nil
        }
        super.tearDown()
    }

    private func make() async throws -> (URL, Capture) {
        let folder = try makeTempFolder("LongCapture")
        let settings = AppSettings(defaults: UserDefaults(suiteName: suiteName + ".make")!)
        defer { UserDefaults().removePersistentDomain(forName: suiteName + ".make") }
        settings.addBorder = true
        let scrolling = FakeScrolling(), presenter = FakePresenter(), permission = FakePermission()
        permission.isGranted = true
        scrolling.image = CapturedImage(image: Self.image(Self.pixels, marked: CGRect(x: 0, y: 0, width: 1200, height: 900)), scale: 2)
        let coordinator = CaptureCoordinator(
            capturer: FakeCapturer(), permission: permission, permissionUI: FakePermissionUI(), selection: FakeSelection(), presenter: presenter,
            errors: FakeErrors(), store: CaptureStore(root: folder), settings: settings,
            actions: CaptureActions(settings: settings, pasteboard: makeTestPasteboard(), savePanel: FakeSavePanel()),
            currentDisplay: { (id: CGMainDisplayID(), frame: CGRect(x: 0, y: 0, width: 1440, height: 900)) }, isControlDown: { false },
            sound: FakeSound(), scrolling: scrolling)
        await coordinator.startScrolling()
        return (folder, try XCTUnwrap(presenter.presented.first))
    }

    /// Blue, with `marked` (from the upper left corner) in red.
    private static func image(_ size: CGSize, marked: CGRect) -> CGImage {
        let ctx = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1))
        ctx.fill(CGRect(origin: .zero, size: size))
        ctx.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        ctx.fill(CGRect(x: marked.minX, y: size.height - marked.maxY, width: marked.width, height: marked.height))
        return ctx.makeImage()!
    }

    private func capture(_ size: CGSize, marked: CGRect, scale: CGFloat = 1) throws -> Capture {
        let url = tmp.appendingPathComponent("\(UUID().uuidString).png")
        try ImageFileWriter.writePNG(Self.image(size, marked: marked), scale: scale, to: url)
        return Capture(id: UUID(), fileURL: url, pixelSize: size, scale: scale, kind: .area, screenRect: nil, displayID: CGMainDisplayID(),
                       createdAt: Date(), savedURL: nil)
    }

    private func isRed(_ color: NSColor?) -> Bool {
        guard let color = color?.usingColorSpace(.sRGB) else { return false }
        return color.redComponent > 0.6 && color.blueComponent < 0.4
    }

    // MARK: Files

    func testLongCaptureWritesAndReadsBackAsPNG() throws {
        XCTAssertEqual(long.pixelSize, Self.pixels, "the border is inside it")
        let decoded = try ImageCodec.decode(url: long.fileURL)
        XCTAssertEqual(CGSize(width: decoded.width, height: decoded.height), Self.pixels)
        XCTAssertEqual(decoded.scale, 2)
    }

    func testLongCaptureCanBeSavedInEveryFormat() throws {
        for format in ExportFormat.allCases.map({ $0.fitting(Self.pixels) }) {
            let data = try ExportFormat.encodeFile(at: long.fileURL, scale: 2, as: format)
            let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil), format.title)
            let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil), format.title)
            XCTAssertEqual(CGSize(width: image.width, height: image.height), Self.pixels, format.title)
        }
    }

    func testACaptureTooLongForWebPLeavesAsPNG() {
        XCTAssertGreaterThan(Self.pixels.height, ExportFormat.webPMaxSide)
        XCTAssertEqual(ExportFormat.webp.fitting(Self.pixels), .png)
        XCTAssertEqual(ExportFormat.webp.fitting(CGSize(width: 16_383, height: 10)), .webp)
        XCTAssertEqual(ExportFormat.jpeg.fitting(Self.pixels), .jpeg)
    }

    // MARK: The card

    private func card(_ capture: Capture) throws -> ThumbnailView {
        env.quickAccess.present(capture)
        let view = try XCTUnwrap(env.quickAccess.panels[capture.id]?.thumbnail)
        view.layoutSubtreeIfNeeded()
        return view
    }

    /// What the card draws, its first row at the top.
    private func drawn(_ view: NSView) throws -> NSBitmapImageRep {
        let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: rep)
        return rep
    }

    func testTheMiddleOfAVeryTallCaptureCoversTheCard() throws {
        // At the card's width 420 rows of it show, from 5790 on.
        let view = try card(capture(CGSize(width: 588, height: 12_000), marked: CGRect(x: 0, y: 5000, width: 588, height: 1000)))
        XCTAssertEqual(view.imageFrame, CGRect(origin: .zero, size: OverlayLayout.cardSize))
        let rep = try drawn(view), x = rep.pixelsWide / 2
        XCTAssertTrue(isRed(rep.colorAt(x: x, y: rep.pixelsHigh / 4)))
        XCTAssertFalse(isRed(rep.colorAt(x: x, y: rep.pixelsHigh * 3 / 4)))
    }

    func testTheMiddleOfAVeryWideCaptureCoversTheCard() throws {
        let view = try card(capture(CGSize(width: 6000, height: 300), marked: CGRect(x: 2000, y: 0, width: 1000, height: 300)))
        XCTAssertEqual(view.imageFrame, CGRect(origin: .zero, size: OverlayLayout.cardSize))
        let rep = try drawn(view), y = rep.pixelsHigh / 2
        XCTAssertTrue(isRed(rep.colorAt(x: rep.pixelsWide / 4, y: y)))
        XCTAssertFalse(isRed(rep.colorAt(x: rep.pixelsWide * 3 / 4, y: y)))
    }

    func testThumbnailOfALongCaptureIsDownsampled() throws {
        let card = OverlayLayout.cardSize
        let picture = try PosterFrame.part(OverlayLayout.keptPart(of: long.pointSize), of: long.fileURL, media: .image, pointSize: long.pointSize,
                                             zoom: OverlayLayout.zoom(for: long.pointSize), scale: 2)
        XCTAssertLessThanOrEqual(CGFloat(picture.image.width * picture.image.height), 4 * card.width * card.height + 1000)
        XCTAssertEqual(picture.image.width, 420, "as sharp as the display")
        XCTAssertEqual(picture.size.width, 600)
        XCTAssertEqual(picture.size.height, 600 * card.height / card.width, accuracy: 0.01)
    }

    // MARK: The editor

    private func editor(_ capture: Capture) throws -> EditorWindowController {
        let controller = try EditorWindowController(capture: capture, registry: EditorRegistry(), host: nil, settings: settings,
                                                    screens: [NSRect(x: 0, y: 0, width: 1920, height: 1055)])
        addTeardownBlock { @MainActor in controller.close() }
        return controller
    }

    func testEditorOpensALongCaptureAtWindowWidthFromTheStart() throws {
        let controller = try editor(long), canvas = controller.canvas
        let shown = try XCTUnwrap(canvas.viewport).viewRect(fromImage: CGRect(origin: .zero, size: Self.pixels))
        XCTAssertEqual(canvas.zoomPercent, 100, "never above its real size")
        XCTAssertEqual(shown.minY, 24, accuracy: 0.01); XCTAssertEqual(shown.midX, canvas.bounds.midX, accuracy: 0.01)
        XCTAssertFalse(canvas.followsFit, "nothing puts it back to all of it by itself")
        // The panel makes the canvas narrower.
        controller.openBackgroundPanel()
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        XCTAssertEqual(canvas.zoomPercent, 100)
        // Zoom to Fit still does.
        canvas.zoomToFit(nil)
        let whole = try XCTUnwrap(canvas.viewport).viewRect(fromImage: CGRect(origin: .zero, size: Self.pixels))
        XCTAssertTrue(canvas.bounds.contains(whole), "\(whole) in \(canvas.bounds)")
    }

    func testLongCaptureOpensInTheEditorAndExportsAtFullSize() throws {
        let controller = try editor(long), none = Modifiers(shift: false, option: false, command: false)
        _ = controller.editor.setTool(tool: .filledRectangle)
        _ = controller.editor.pointerDown(p: FfiPoint(x: 200, y: 16_000), m: none, zoom: 1, clickCount: 1)
        _ = controller.editor.pointerDrag(p: FfiPoint(x: 900, y: 16_300), m: none, zoom: 1)
        _ = controller.editor.pointerUp(p: FfiPoint(x: 900, y: 16_300), m: none, zoom: 1)
        let url = tmp.appendingPathComponent("annotated.png")
        try EditorExport.flatten(editor: controller.editor, decoded: controller.decoded, to: url)
        let out = try ImageCodec.decode(url: url)
        XCTAssertEqual(CGSize(width: out.width, height: out.height), Self.pixels)
        let at = (16_150 * out.width + 550) * 4
        XCTAssertNotEqual([UInt8](out.rgba[at..<at + 3]), [0, 0, 255], "drawn on at its very end")
    }

    // MARK: Pins

    func testPinnedLongCaptureFitsTheScreen() throws {
        env.pin(long)
        let panel = try XCTUnwrap(env.pins.panels.last), screen = try XCTUnwrap(NSScreen.screen(for: long.displayID) ?? NSScreen.main).visibleFrame
        XCTAssertTrue(screen.insetBy(dx: -0.5, dy: -0.5).contains(panel.frame), "\(panel.frame) in \(screen)")
        XCTAssertEqual(panel.frame.height, screen.height, accuracy: 1, "as large as it can be")
        XCTAssertEqual(panel.frame.width / panel.frame.height, Self.pixels.width / Self.pixels.height, accuracy: 0.001)
        XCTAssertEqual(panel.controls.zoom, panel.model.zoom)
        // Edited meanwhile, it does not jump to its real size.
        panel.update(long)
        XCTAssertTrue(screen.insetBy(dx: -0.5, dy: -0.5).contains(panel.frame), "\(panel.frame)")
        panel.actualSize()
        XCTAssertEqual(panel.frame.size, long.pointSize)
    }

    // MARK: Looks

    /// A page of text, or a sheet of columns, with something to tell its
    /// start by.
    private func page(_ size: CGSize) throws -> Capture {
        let isTall = size.height > size.width
        let picture = NSImage(size: size, flipped: true) { rect in
            NSColor.white.setFill()
            rect.fill()
            for index in 0..<Int((isTall ? rect.height : rect.width) / 60) {
                let start = CGFloat(index) * 60
                (index == 0 ? NSColor.systemIndigo : index % 12 == 1 ? .systemOrange : .lightGray).setFill()
                let length = (isTall ? rect.width : rect.height) - CGFloat(index * 97 % 400) * (isTall ? 1 : 0.2)
                (isTall ? CGRect(x: 40, y: start + 16, width: length - 80, height: 28) : CGRect(x: start + 8, y: 20, width: 44, height: length - 40)).fill()
            }
            return true
        }
        let url = tmp.appendingPathComponent("\(UUID().uuidString).png")
        let rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height), bitsPerSample: 8,
                                                 samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0,
                                                 bitsPerPixel: 0))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        picture.draw(in: CGRect(origin: .zero, size: size))
        NSGraphicsContext.restoreGraphicsState()
        try ImageFileWriter.writePNG(try XCTUnwrap(rep.cgImage), scale: 2, to: url)
        return Capture(id: UUID(), fileURL: url, pixelSize: size, scale: 2, kind: .area, screenRect: nil, displayID: CGMainDisplayID(),
                       createdAt: Date(), savedURL: nil)
    }

    func testRenderLongCaptures() async throws {
        guard let dir = ProcessInfo.processInfo.environment["NBS_SNAPSHOT_DIR"] else { throw XCTSkip("NBS_SNAPSHOT_DIR is not set") }
        func write(_ view: NSView, _ name: String) throws {
            try XCTUnwrap(try drawn(view).representation(using: .png, properties: [:]))
                .write(to: URL(fileURLWithPath: dir).appendingPathComponent("long-\(name).png"))
        }
        for (name, size) in [("tall", CGSize(width: 1600, height: 16_000)), ("wide", CGSize(width: 16_000, height: 1200))] {
            let capture = try page(size)
            try write(try card(capture), "card-\(name)")
            env.history.record(capture)
            let controller = try editor(capture)
            controller.window?.contentView?.layoutSubtreeIfNeeded()
            try write(try XCTUnwrap(controller.window?.contentView), "editor-\(name)")
        }
        let history = HistoryWindowController(history: env.history, retention: { .week1 }, setRetention: { _ in }, perform: { _, _ in }, openSettings: {})
        defer { history.close() }
        history.show()
        for entry in env.history.entries { _ = await history.thumbnail(for: entry.id) }
        try await Task.sleep(for: .milliseconds(100))
        history.reload()
        let view = try XCTUnwrap(history.window?.contentView)
        view.layoutSubtreeIfNeeded()
        try write(view, "history")
    }
}
