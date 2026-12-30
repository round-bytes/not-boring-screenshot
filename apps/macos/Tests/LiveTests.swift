import AppKit
import AVFoundation
import ScreenCaptureKit
import XCTest
@testable import NotBoringScreenshot

/// What only the real screen can show. Skipped unless NBS_LIVE_DIR, where
/// the pictures go, is set; needs the screen recording permission, and
/// TextEdit open on a text for the ones that take its window.
@MainActor
final class LiveTests: XCTestCase {
    private var out: URL!

    override func setUp() async throws {
        guard let path = ProcessInfo.processInfo.environment["NBS_LIVE_DIR"] else { throw XCTSkip("NBS_LIVE_DIR is not set") }
        guard CGPreflightScreenCaptureAccess() else { throw XCTSkip("no screen recording permission") }
        out = URL(fileURLWithPath: path)
    }

    private func write(_ image: CGImage, _ name: String) throws {
        try XCTUnwrap(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])).write(to: out.appendingPathComponent("\(name).png"))
    }

    private func textEdit() async throws -> WindowInfo {
        let windows = try await SCKScreenCapturer().windows()
        guard let window = windows.first(where: { $0.appName == "TextEdit" && $0.title.contains("Words") }) else { throw XCTSkip("TextEdit is not open on the text") }
        return window
    }

    /// The real display, and the same with the strip black as a full-screen
    /// app leaves it.
    func testTheStripBesideTheCameraIsCutOff() async throws {
        let screen = try XCTUnwrap(NSScreen.main), id = try XCTUnwrap(screen.displayID), inset = NotchCrop.inset(of: id)
        guard inset > 0 else { throw XCTSkip("no camera housing") }
        let capturer = SCKScreenCapturer()
        let usual = try await capturer.captureDisplay(id, showsCursor: false)
        XCTAssertEqual(NotchCrop.apply(usual, inset: inset).image.height, usual.image.height, "the menu bar stays")
        let context = try XCTUnwrap(CGContext(data: nil, width: usual.image.width, height: usual.image.height, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(usual.image, in: CGRect(x: 0, y: 0, width: usual.image.width, height: usual.image.height))
        let rows = inset * usual.scale
        context.setFillColor(.black)
        context.fill(CGRect(x: 0, y: CGFloat(usual.image.height) - rows, width: CGFloat(usual.image.width), height: rows))
        let full = CapturedImage(image: try XCTUnwrap(context.makeImage()), scale: usual.scale)
        XCTAssertEqual(NotchCrop.apply(full, inset: inset).image.height, usual.image.height - Int(rows))
    }

    /// Text of another app: captured, found, and highlighted in the editor.
    func testTheHighlighterFitsRealText() async throws {
        let window = try await textEdit()
        let shot = try await SCKScreenCapturer().captureWindow(window.id, includeShadow: false)
        let file = out.appendingPathComponent("live-text.png")
        try ImageFileWriter.writePNG(shot.image, scale: shot.scale, to: file)
        let capture = Capture(id: UUID(), fileURL: file, pixelSize: CGSize(width: shot.image.width, height: shot.image.height), scale: shot.scale, kind: .window,
                              screenRect: nil, displayID: CGMainDisplayID(), createdAt: Date(), savedURL: nil)
        let controller = try EditorWindowController(capture: capture, registry: EditorRegistry(), host: nil)
        defer { controller.close() }
        controller.topBarChoseTool(.highlighter)
        await controller.textLineSearch?.value
        let lines = await VisionTextLineFinder().lines(in: shot.image).sorted { $0.minY < $1.minY }
        XCTAssertGreaterThanOrEqual(lines.count, 3)
        let line = try XCTUnwrap(lines.dropLast().last), window2 = try XCTUnwrap(controller.window), canvas = controller.canvas
        window2.orderFrontRegardless()
        try await Task.sleep(for: .milliseconds(300))
        let viewport = try XCTUnwrap(canvas.viewport)
        func mouse(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat) throws -> NSEvent {
            let at = canvas.convert(viewport.viewRect(fromImage: CGRect(x: x, y: y, width: 0, height: 0)).origin, to: nil)
            return try XCTUnwrap(NSEvent.mouseEvent(with: type, location: at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                    windowNumber: window2.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        }
        // Not quite level, as a hand does it.
        canvas.mouseDown(with: try mouse(.leftMouseDown, line.minX + 4, line.midY + 4))
        canvas.mouseDragged(with: try mouse(.leftMouseDragged, line.midX, line.midY - 3))
        canvas.mouseDragged(with: try mouse(.leftMouseDragged, line.maxX, line.midY - 6))
        canvas.mouseUp(with: try mouse(.leftMouseUp, line.maxX, line.midY - 6))
        XCTAssertTrue(controller.editor.canUndo())
        try await Task.sleep(for: .milliseconds(700))
        let made = try ScreenPhoto.photograph([window2], in: window2.frame)
        try XCTUnwrap(made.representation(using: .png, properties: [:])).write(to: out.appendingPathComponent("live-highlight.png"))
    }

    /// One window of another app, with rings, keys and a camera over it. The
    /// camera is a stand-in, so that nobody is filmed.
    func testOneWindowIsRecordedWithWhatGoesOverIt() async throws {
        let window = try await textEdit()
        let suite = "LiveTests.\(UUID().uuidString)", settings = AppSettings(defaults: UserDefaults(suiteName: suite)!)
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        settings.showCamera = true; settings.showKeystrokes = true; settings.highlightClicks = true
        let cameras = FakeCameras(), keys = FakeKeys(), clicks = FakeClicks()
        let inPicture = InPicture(inputs: .fake(cameras: cameras, keys: keys, clicks: clicks), settings: settings, notices: FakeNotices())
        inPicture.show(in: window.frame)
        inPicture.panels.forEach { $0.orderFrontRegardless() }
        cameras.opened.first?.picture.backgroundColor = NSColor.systemTeal.cgColor
        var options = RecordingOptions(); options.includesOverlays = true; options.fps = 30
        let (source, size) = try await ScreenSources(hidesDesktopIcons: { false }).source(for: .window(window), options: options)
        XCTAssertEqual(size.pixels.width, window.frame.width * 2, accuracy: 2)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("live-\(UUID()).mp4")
        let writer = try MovieWriter(url: url, size: size.pixels, fps: 30, sounds: [], isMono: false, now: { CMClockGetTime(CMClockGetHostTimeClock()) })
        defer { try? FileManager.default.removeItem(at: url) }
        source.onVideo = { writer.append(video: $0) }
        try await source.start()
        for _ in 0..<6 {
            clicks.onClick?(CGPoint(x: window.frame.midX, y: window.frame.midY))
            keys.onKey?(KeyPress(keyCode: 1, characters: "s", modifiers: [.command]))
            try await Task.sleep(for: .milliseconds(300))
        }
        await source.stop()
        inPicture.clear()
        _ = try await writer.finish()
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.requestedTimeToleranceBefore = .zero
        try write(try await generator.image(at: CMTime(seconds: 1, preferredTimescale: 600)).image, "live-window-recording")
    }

    /// The picture a real display shows, with the pointer drawn as it looks.
    func testTheSystemsPointerIsKnownWhileAnotherAppIsInFront() throws {
        let shape = try XCTUnwrap(PointerShapes().now())
        XCTAssertGreaterThan(shape.picture.count, 100)
        try shape.picture.write(to: out.appendingPathComponent("live-pointer.png"))
    }

    /// Two fingers on the trackpad, as the system sends them to the window.
    func testASwipeArrivesAsTheSystemSendsIt() throws {
        func event(_ phase: Int64, dx: Int32) throws -> NSEvent {
            let event = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: 0, wheel2: dx, wheel3: 0))
            event.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
            event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            return try XCTUnwrap(NSEvent(cgEvent: event))
        }
        let suite = "LiveTests.\(UUID().uuidString)", settings = AppSettings(defaults: UserDefaults(suiteName: suite)!)
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        settings.overlaySide = .left
        let controller = QuickAccessController(settings: settings, actions: CaptureActions(settings: settings, pasteboard: makeTestPasteboard(), savePanel: FakeSavePanel()),
                                               hooks: FakeHooks(isCloudAvailable: false))
        controller.schedule = { _, _ in {} }
        let file = out.appendingPathComponent("live-card.png"), id = UUID()
        try ImageFileWriter.writePNG(makeTestImage(), scale: 1, to: file)
        controller.present(Capture(id: id, fileURL: file, pixelSize: CGSize(width: 20, height: 10), scale: 1, kind: .area, screenRect: nil,
                                   displayID: CGMainDisplayID(), createdAt: Date(), savedURL: nil))
        let card = try XCTUnwrap(controller.panels[id]?.thumbnail)
        let first = try event(1, dx: 0)
        XCTAssertEqual(first.phase, .began)
        let sign: Int32 = first.isDirectionInvertedFromDevice ? 1 : -1
        card.scrollWheel(with: first)
        for _ in 0..<5 { card.scrollWheel(with: try event(2, dx: -20 * sign)) }
        card.scrollWheel(with: try event(4, dx: 0))
        XCTAssertFalse(controller.isShowing(id: id))
        controller.closeAll()
    }

    /// A file on the pasteboard of a drag, as Finder puts it there, dropped
    /// on the canvas of a real window.
    func testAPictureDraggedFromFinderLands() async throws {
        final class Drag: NSObject, NSDraggingInfo {
            let draggingPasteboard: NSPasteboard, draggingLocation: NSPoint
            weak var window: NSWindow?
            init(_ board: NSPasteboard, _ at: NSPoint, _ window: NSWindow) { (draggingPasteboard, draggingLocation, self.window) = (board, at, window) }
            var draggingDestinationWindow: NSWindow? { window }
            var draggingSourceOperationMask: NSDragOperation { .copy }
            var draggedImageLocation: NSPoint { draggingLocation }
            var draggedImage: NSImage? { nil }
            var draggingSource: Any? { nil }
            var draggingSequenceNumber: Int { 1 }
            func slideDraggedImage(to screenPoint: NSPoint) {}
            var draggingFormation: NSDraggingFormation = .default
            var animatesToDestination = false
            var numberOfValidItemsForDrop = 1
            func enumerateDraggingItems(options: NSDraggingItemEnumerationOptions, for view: NSView?, classes: [AnyClass],
                                        searchOptions: [NSPasteboard.ReadingOptionKey: Any], using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
            var springLoadingHighlight: NSSpringLoadingHighlight { .none }
            func resetSpringLoading() {}
        }
        let base = out.appendingPathComponent("live-base.png"), dropped = out.appendingPathComponent("live-dropped.png")
        try ImageFileWriter.writePNG(makeTestImage(width: 600, height: 400), scale: 1, to: base)
        try ImageFileWriter.writePNG(makeTestImage(width: 120, height: 80), scale: 1, to: dropped)
        let controller = try EditorWindowController(capture: Capture(id: UUID(), fileURL: base, pixelSize: CGSize(width: 600, height: 400), scale: 1, kind: .area,
            screenRect: nil, displayID: CGMainDisplayID(), createdAt: Date(), savedURL: nil), registry: EditorRegistry(), host: nil)
        defer { controller.close() }
        let window = try XCTUnwrap(controller.window), canvas = controller.canvas
        window.orderFrontRegardless()
        try await Task.sleep(for: .milliseconds(300))
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        board.writeObjects([dropped as NSURL])
        let drag = Drag(board, canvas.convert(CGPoint(x: canvas.bounds.midX, y: canvas.bounds.midY), to: nil), window)
        XCTAssertEqual(canvas.draggingEntered(drag), .copy)
        XCTAssertTrue(canvas.performDragOperation(drag))
        XCTAssertEqual(controller.editor.selectedShapeKind(), .image)
    }

    /// NBS_LIVE_AREA ("x,y,width,height" in points from the screen's upper
    /// left corner) is captured for NBS_LIVE_SECONDS while someone, or a
    /// script, scrolls what is there. Every frame has to find its place. With
    /// NBS_LIVE_FILM the screen is filmed meanwhile, with what the user sees.
    func testWhatIsScrolledIsCapturedWhole() async throws {
        let environment = ProcessInfo.processInfo.environment
        let sides = (environment["NBS_LIVE_AREA"] ?? "").split(separator: ",").compactMap { Double($0) }
        guard sides.count == 4 else { throw XCTSkip("NBS_LIVE_AREA is not set") }
        let screen = try XCTUnwrap(NSScreen.screens.first), id = try XCTUnwrap(screen.displayID)
        let rect = CGRect(x: sides[0], y: screen.frame.maxY - sides[1] - sides[3], width: sides[2], height: sides[3])
        let session = ScrollingSession(sources: ScreenSources(hidesDesktopIcons: { false }), watch: FakeRecordingWatch())
        let suite = "LiveTests.\(UUID().uuidString)", defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        let scrolls = FakeScrolls(), notices = FakeNotices()
        let flow = ScrollingFlow(session: session, overlay: SelectionOverlayController(screens: { [] }, cancelKey: FakeCancelKey()),
                                 shortcuts: ScrollingShortcutStore(defaults: defaults, isCloudAvailable: false),
                                 autoScroll: AutoScrollSwitch(AppSettings(defaults: defaults), permission: scrolls, notices: notices, explain: { false }), scrolls: scrolls,
                                 keys: SessionKeys(chords: FakeChordRegistrar(), escape: FakeCancelKey(), isDown: { _ in false }))
        var came: [String: Int] = [:]
        session.onPush = { push in
            if case .appended = push { came["appended", default: 0] += 1 } else { came["\(push)", default: 0] += 1 }
        }
        let film = environment["NBS_LIVE_FILM"] == nil ? nil : try await ScreenFilm(of: id, to: out.appendingPathComponent("live-scrolling.mp4"))
        let seconds = environment["NBS_LIVE_SECONDS"].flatMap(Double.init) ?? 10
        let ending = Task {
            let until = ContinuousClock.now + .seconds(seconds)
            while ContinuousClock.now < until {
                if film != nil { flow.stage.panels.filter { !$0.isVisible }.forEach { $0.orderFrontRegardless() } }
                try? await Task.sleep(for: .milliseconds(50))
            }
            session.done()
        }
        let result = try await flow.capture(from: (rect, id, screen.frame), on: (id, screen.frame))
        await ending.value
        try await film?.end()
        let picture = try XCTUnwrap(result).image.image
        print("SCROLLED", picture.width, picture.height, came)
        try write(picture, "live-scrolled")
        XCTAssertGreaterThan(picture.height, Int(rect.height * 2))
        XCTAssertNil(came["lost"]); XCTAssertNil(came["ambiguous"])
    }
}
