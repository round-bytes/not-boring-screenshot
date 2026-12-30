import AppKit
import XCTest
@testable import NotBoringScreenshot

/// Snapshots the test hands out, or holds back.
final class FakeSnapshotter: DisplaySnapshotting, @unchecked Sendable {
    private let lock = NSLock()
    private var _requests: [CGDirectDisplayID] = []
    var requests: [CGDirectDisplayID] { lock.withLock { _requests } }
    /// A display without an image never answers.
    var images: [CGDirectDisplayID: CGImage] = [:]

    func snapshot(_ display: CGDirectDisplayID) async throws -> CGImage {
        lock.withLock { _requests.append(display) }
        if let image = images[display] { return image }
        try await Task.sleep(for: .seconds(3600))
        throw CancellationError()
    }
}

/// An image of four quarters, so a turned, flipped or shifted crop shows:
/// top left red, top right green, bottom left blue, bottom right white.
func makeQuarters(width: Int, height: Int) -> CGImage {
    let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let w = CGFloat(width) / 2, h = CGFloat(height) / 2
    for (color, x, y) in [((1, 0, 0), 0, h), ((0, 1, 0), w, h), ((0, 0, 1), 0, 0), ((1, 1, 1), w, 0)] as [((CGFloat, CGFloat, CGFloat), CGFloat, CGFloat)] {
        context.setFillColor(CGColor(srgbRed: color.0, green: color.1, blue: color.2, alpha: 1))
        context.fill(CGRect(x: x, y: y, width: w, height: h))
    }
    return context.makeImage()!
}

/// The pixel at `x`, `y` from the top left, in sRGB.
func pixel(_ image: CGImage, _ x: Int, _ y: Int) -> [UInt8] {
    var bytes = [UInt8](repeating: 0, count: 4)
    guard let one = image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)) else { return bytes }
    bytes.withUnsafeMutableBytes { buffer in
        let context = CGContext(data: buffer.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(one, in: CGRect(x: 0, y: 0, width: 1, height: 1))
    }
    return bytes
}

@MainActor
final class FreezeAndMagnifierTests: XCTestCase {
    private var tmp: URL!
    private var suiteName: String!
    private var settings: AppSettings!
    private var capturer: FakeCapturer!
    private var snapshots: FakeSnapshotter!
    private var presenter: FakePresenter!
    private var overlay: SelectionOverlayController!
    private var allInOne: AllInOneController!
    private var ticker: FakeTicker!
    private var coordinator: CaptureCoordinator!
    private var limitReached: CheckedContinuation<Void, Never>?
    private var refreshes: [CheckedContinuation<Void, Never>] = []
    private let screen = CGRect(x: 0, y: 0, width: 200, height: 100)
    private let red: [UInt8] = [255, 0, 0, 255], green: [UInt8] = [0, 255, 0, 255], blue: [UInt8] = [0, 0, 255, 255],
                white: [UInt8] = [255, 255, 255, 255]

    override func setUp() async throws {
        tmp = try makeTempFolder("FreezeAndMagnifierTests")
        suiteName = "FreezeAndMagnifierTests.\(UUID().uuidString)"
        settings = AppSettings(defaults: UserDefaults(suiteName: suiteName)!)
        settings.saveFolder = tmp; settings.windowBackground = .transparent
        capturer = FakeCapturer(); snapshots = FakeSnapshotter(); presenter = FakePresenter(); ticker = FakeTicker()
        snapshots.images[1] = makeQuarters(width: 400, height: 200)
        overlay = SelectionOverlayController(screens: { [] }, cancelKey: FakeCancelKey(), settings: settings)
        allInOne = AllInOneController(overlay: overlay)
        let displays = FakeDisplays()
        displays.connected[1] = ("D1", screen)
        let permission = FakePermission(); permission.isGranted = true
        let screen = self.screen
        coordinator = CaptureCoordinator(
            capturer: capturer, permission: permission, permissionUI: FakePermissionUI(), selection: overlay, presenter: presenter,
            errors: FakeErrors(), store: CaptureStore(root: tmp.appendingPathComponent("Captures")), settings: settings,
            actions: CaptureActions(settings: settings, pasteboard: makeTestPasteboard(), savePanel: FakeSavePanel()),
            currentDisplay: { (id: 1, frame: screen) }, isControlDown: { false }, displays: displays, sound: FakeSound(),
            windowDisplay: { $0.intersects(screen) ? (1, screen) : nil }, modifierFlags: { [] }, allInOne: allInOne,
            selfTimer: SelfTimerController(ticker: ticker, cancelKey: FakeCancelKey(), displays: displays, settle: {}),
            snapshots: snapshots, allDisplays: { [1] },
            freezeLimit: { [unowned self] in await withCheckedContinuation { self.limitReached = $0 } },
            refreshDelay: { [unowned self] in await withCheckedContinuation { self.refreshes.append($0) } })
    }

    override func tearDown() async throws {
        limitReached?.resume(); refreshes.forEach { $0.resume() }
        try? FileManager.default.removeItem(at: tmp)
        UserDefaults().removePersistentDomain(forName: suiteName)
    }

    private func wait(_ what: String = "", until condition: () -> Bool) async {
        for _ in 0..<2000 where !condition() { try? await Task.sleep(for: .milliseconds(1)) }
        XCTAssertTrue(condition(), what)
    }

    private func drag(_ rect: CGRect) {
        overlay.mouseDown(at: CGPoint(x: rect.minX, y: rect.minY), screenFrame: screen, displayID: 1)
        overlay.mouseDragged(to: CGPoint(x: rect.maxX, y: rect.maxY))
        overlay.mouseUp()
    }

    private func presentedImage() throws -> CGImage {
        let url = try XCTUnwrap(presenter.presented.last).fileURL
        return try XCTUnwrap(NSBitmapImageRep(data: Data(contentsOf: url))?.cgImage)
    }

    // MARK: Freeze

    func testFrozenCaptureCropsTheSnapshot() async throws {
        settings.freezeScreen = true
        let task = Task { await coordinator.start(.area) }
        await wait("overlay up") { overlay.isSelecting }
        XCTAssertNotNil(overlay.frozen[1], "the overlay shows the snapshot")
        drag(CGRect(x: 90, y: 40, width: 20, height: 20))        // over the middle: a corner of each quarter
        await task.value
        XCTAssertTrue(capturer.calls.isEmpty, "nothing taken live")
        let image = try presentedImage()
        XCTAssertEqual([image.width, image.height], [40, 40]); XCTAssertEqual(presenter.presented.last?.scale, 2)
        XCTAssertEqual(pixel(image, 2, 2), red); XCTAssertEqual(pixel(image, 37, 2), green)
        XCTAssertEqual(pixel(image, 2, 37), blue); XCTAssertEqual(pixel(image, 37, 37), white)
        XCTAssertTrue(overlay.frozen.isEmpty, "let go with the overlay")
    }

    func testFreezeFallsBackToLiveAfter150ms() async {
        settings.freezeScreen = true
        snapshots.images = [:]
        let task = Task { await coordinator.start(.area) }
        await wait("the limit is waited for") { limitReached != nil && !snapshots.requests.isEmpty }
        XCTAssertFalse(overlay.isSelecting, "not up yet")
        limitReached?.resume(); limitReached = nil
        await wait("overlay up, live") { overlay.isSelecting }
        XCTAssertTrue(overlay.frozen.isEmpty)
        drag(CGRect(x: 10, y: 10, width: 20, height: 20))
        await task.value
        XCTAssertEqual(capturer.calls, [.rect(CGRect(x: 10, y: 70, width: 20, height: 20), id: 1, showsCursor: false)])
    }

    func testOverlayOpensBeforeTheSnapshotWhenFreezeIsOff() async {
        settings.crosshairMode = .enabled; settings.showMagnifier = true
        snapshots.images = [:]                                   // asked for, never answered
        let task = Task { await coordinator.start(.area) }
        await wait("overlay up") { overlay.isSelecting }
        XCTAssertNil(limitReached)
        overlay.cancel()
        await task.value
    }

    func testNothingIsSnapshottedWhenBothAreOff() async {
        let task = Task { await coordinator.start(.area) }
        await wait { overlay.isSelecting }
        overlay.cancel()
        await task.value
        XCTAssertTrue(snapshots.requests.isEmpty)
    }

    func testAFrozenWindowIsCutFromTheSnapshot() async throws {
        settings.freezeScreen = true
        func pick(_ frame: CGRect) async {
            capturer.windowList = [WindowInfo(id: 7, frame: frame, appName: "A", title: "T")]
            let task = Task { await coordinator.start(.window) }
            await wait { overlay.isSelecting }
            await wait("window listed") {
                overlay.mouseMoved(to: CGPoint(x: frame.midX, y: frame.midY))
                return overlay.highlightedWindow != nil
            }
            overlay.mouseDown(at: CGPoint(x: frame.midX, y: frame.midY), screenFrame: screen, displayID: 1)
            await task.value
        }
        await pick(CGRect(x: 90, y: 40, width: 20, height: 20))
        XCTAssertTrue(capturer.calls.isEmpty)
        XCTAssertEqual(pixel(try presentedImage(), 2, 2), red)
        XCTAssertEqual(presenter.presented.last?.kind, .window)
        // Partly off the display: the snapshot does not have all of it.
        await pick(CGRect(x: 150, y: 40, width: 100, height: 20))
        XCTAssertEqual(capturer.calls, [.window(id: 7, includeShadow: true)])
    }

    func testFrozenAllInOne() async throws {
        settings.freezeScreen = true
        func open(_ key: String) async {
            let task = Task { await coordinator.startAllInOne() }
            await wait { overlay.isAdjusting }
            overlay.updateAdjusted { $0.beginAdjusting(CGRect(x: 90, y: 40, width: 20, height: 20), in: screen) }
            _ = overlay.onKey?(keyEvent(key))
            if key == "t" {
                await wait { ticker.isRunning }
                XCTAssertTrue(overlay.frozen.isEmpty, "the live screen is back while it counts")
                XCTAssertTrue(capturer.calls.isEmpty)
                ticker.advance(5)
            }
            await task.value
        }
        await open("a")
        XCTAssertEqual(pixel(try presentedImage(), 37, 2), green); XCTAssertTrue(capturer.calls.isEmpty)
        await open("f")
        let whole = try presentedImage()
        XCTAssertEqual([whole.width, whole.height], [400, 200]); XCTAssertTrue(capturer.calls.isEmpty)
        await open("t")
        XCTAssertEqual(capturer.calls.count, 1, "a timed capture is always live")
    }

    func testFullscreenAndPreviousAreaStayLive() async {
        settings.freezeScreen = true
        await coordinator.start(.fullscreen)
        XCTAssertEqual(capturer.calls.count, 1); XCTAssertTrue(snapshots.requests.isEmpty)
        let displays = FakeDisplays(); displays.connected[1] = ("D1", screen)
        LastSelectionStore(settings: settings, displays: displays).remember(CGRect(x: 10, y: 10, width: 50, height: 40), display: 1, screenFrame: screen)
        await coordinator.startPreviousArea()
        XCTAssertEqual(capturer.calls.count, 2); XCTAssertTrue(snapshots.requests.isEmpty)
    }

    func testSnapshotsComeThroughTheCapturersOwnFilter() async throws {
        _ = try await CapturerSnapshots(capturer: capturer).snapshot(3)
        XCTAssertEqual(capturer.calls, [.display(id: 3, showsCursor: false)], "the pointer is not in it")
    }

    /// The frozen image as the system lays it out, in a window nobody sees.
    func testTheFrozenImageIsOnScreenTheRightWayUp() throws {
        let view = FrozenView(frame: CGRect(x: 0, y: 0, width: 200, height: 100))
        let window = NSWindow(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.contentView = view
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        view.image = makeQuarters(width: 400, height: 200)
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        let layer = try XCTUnwrap(view.layer?.sublayers?.first)
        XCTAssertEqual(layer.frame, view.bounds)
        XCTAssertNotNil(layer.contents)
        let context = CGContext(data: nil, width: 200, height: 100, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        try XCTUnwrap(view.layer).render(in: context)
        let shown = try XCTUnwrap(context.makeImage())
        XCTAssertEqual(pixel(shown, 10, 10), red); XCTAssertEqual(pixel(shown, 190, 10), green)
        XCTAssertEqual(pixel(shown, 10, 90), blue); XCTAssertEqual(pixel(shown, 190, 90), white)
        view.image = nil
        XCTAssertNil(layer.contents, "let go")
    }

    // MARK: Magnifier

    func testMagnifierSourceRectIsCentredOnThePointer() {
        XCTAssertEqual(Magnifier.size, CGSize(width: 133, height: 133), "19 points, 7 times as large")
        // As much of the screen at 1x and at 2x, the pointer's own point in the middle.
        XCTAssertEqual(Magnifier.sourceRect(around: CGPoint(x: 50, y: 20), scale: 2), CGRect(x: 82, y: 22, width: 38, height: 38))
        XCTAssertEqual(Magnifier.sourceRect(around: CGPoint(x: 50, y: 20), scale: 1), CGRect(x: 41, y: 11, width: 19, height: 19))
        // Half a point on is the next pixel at 2x and the same one at 1x.
        XCTAssertEqual(Magnifier.sourceRect(around: CGPoint(x: 50.5, y: 20), scale: 2).minX, 83)
        XCTAssertEqual(Magnifier.sourceRect(around: CGPoint(x: 50.5, y: 20), scale: 1).minX, 41)
    }

    func testMagnifierFlipsNearTheRightAndBottomEdges() {
        let bounds = CGRect(x: 0, y: 0, width: 1440, height: 900), size = Magnifier.size
        func frame(_ p: CGPoint) -> CGRect { Magnifier.frame(beside: p, in: bounds) }
        let usual = frame(CGPoint(x: 700, y: 450))
        XCTAssertGreaterThan(usual.minX, 700); XCTAssertLessThan(usual.maxY, 450)
        XCTAssertLessThan(frame(CGPoint(x: 1430, y: 450)).maxX, 1430)
        XCTAssertGreaterThan(frame(CGPoint(x: 700, y: 10)).minY, 10)
        for x in stride(from: CGFloat(0), through: 1440, by: 60) {
            for y in stride(from: CGFloat(0), through: 900, by: 50) {
                let f = frame(CGPoint(x: x, y: y))
                XCTAssertTrue(bounds.contains(f)); XCTAssertFalse(f.contains(CGPoint(x: x, y: y))); XCTAssertEqual(f.size, size)
            }
        }
    }

    func testMagnifierNeedsCrosshair() async {
        settings.showMagnifier = true
        let task = Task { await overlay.select(mode: .area) }
        await wait { overlay.isSelecting }
        overlay.mouseMoved(to: CGPoint(x: 50, y: 50))
        XCTAssertNil(overlay.magnifierPoint, "crosshair mode is off")
        settings.crosshairMode = .enabled
        XCTAssertEqual(overlay.magnifierPoint, CGPoint(x: 50, y: 50))
        overlay.mouseDown(at: CGPoint(x: 50, y: 50), screenFrame: screen, displayID: 1)
        overlay.mouseDragged(to: CGPoint(x: 80, y: 70))
        XCTAssertEqual(overlay.magnifierPoint, CGPoint(x: 80, y: 70), "it helps to end the drag as well")
        settings.showMagnifier = false
        XCTAssertNil(overlay.magnifierPoint)
        settings.showMagnifier = true
        overlay.cancel(); _ = await task.value
        XCTAssertNil(overlay.magnifierPoint)

        let picking = Task { await overlay.select(mode: .window) }
        await wait { overlay.isSelecting }
        XCTAssertNil(overlay.magnifierPoint, "not over windows")
        overlay.cancel(); _ = await picking.value
        let adjusting = Task { await overlay.adjust(CGRect(x: 10, y: 10, width: 50, height: 50), displayID: 1, screenFrame: screen) }
        await wait { overlay.isAdjusting }
        XCTAssertNil(overlay.magnifierPoint, "not in All-In-One")
        overlay.cancel(); _ = await adjusting.value
        overlay.dismiss()
    }

    func testLivePixelsAreRefreshedWhileTheOverlayIsUp() async {
        settings.crosshairMode = .enabled; settings.showMagnifier = true
        let task = Task { await coordinator.start(.area) }
        await wait("first pixels") { overlay.pixels(for: 1) != nil && refreshes.count == 1 }
        XCTAssertTrue(overlay.frozen.isEmpty, "the screen itself is not frozen")
        let second = makeQuarters(width: 40, height: 20)
        snapshots.images[1] = second
        refreshes.removeFirst().resume()
        await wait("a second later") { overlay.pixels(for: 1)?.width == 40 }
        overlay.cancel()
        await task.value
        XCTAssertNil(overlay.pixels(for: 1))
        let asked = snapshots.requests.count
        refreshes.forEach { $0.resume() }; refreshes = []
        try? await Task.sleep(for: .milliseconds(20))
        XCTAssertEqual(snapshots.requests.count, asked, "stops with the overlay")
        XCTAssertNil(overlay.pixels(for: 1))
    }

    /// What the magnifier draws, each source pixel a flat square, not turned or flipped.
    func testTheMagnifierShowsThePixelsUnderThePointer() throws {
        let view = MagnifierView()
        view.show(makeQuarters(width: 400, height: 200), at: CGPoint(x: 100, y: 50), scale: 2)
        let rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(Magnifier.size.width), pixelsHigh: Int(Magnifier.size.height),
                                                 bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                 colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        view.cacheDisplay(in: view.bounds, to: rep)
        func at(_ x: Int, _ y: Int) -> [Int] {
            let c = rep.colorAt(x: x, y: y)!
            return [c.redComponent, c.greenComponent, c.blueComponent].map { Int(($0 * 255).rounded()) }
        }
        // Pixel (200, 100), the first white one, starts the point in the centre, from 63 to 70.
        func isMostly(_ c: [Int], _ want: [Int]) -> Bool { zip(c, want).allSatisfy { abs($0 - $1) < 60 } }
        XCTAssertTrue(isMostly(at(35, 35), [255, 0, 0]), "\(at(35, 35))"); XCTAssertTrue(isMostly(at(95, 35), [0, 255, 0]), "\(at(95, 35))")
        XCTAssertTrue(isMostly(at(35, 95), [0, 0, 255]), "\(at(35, 95))"); XCTAssertTrue(isMostly(at(95, 95), [255, 255, 255]), "\(at(95, 95))")
        XCTAssertTrue(isMostly(at(66, 66), [255, 255, 255]), "the pointer's own point is clear: \(at(66, 66))")
        XCTAssertTrue(isMostly(at(95, 66), [150, 150, 150]), "a bar across: \(at(95, 66))"); XCTAssertTrue(isMostly(at(66, 95), [150, 150, 150]), "and down: \(at(66, 95))")
        XCTAssertEqual(rep.colorAt(x: 0, y: 0)?.alphaComponent ?? 1, 0, accuracy: 0.05, "round corners")
    }

    func testTheSettingsAreStored() {
        XCTAssertFalse(settings.freezeScreen); XCTAssertFalse(settings.showMagnifier)
        settings.freezeScreen = true; settings.showMagnifier = true
        let again = AppSettings(defaults: UserDefaults(suiteName: suiteName)!)
        XCTAssertTrue(again.freezeScreen); XCTAssertTrue(again.showMagnifier)
    }
}
