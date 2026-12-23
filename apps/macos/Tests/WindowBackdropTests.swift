import AppKit
import XCTest
@testable import NotBoringScreenshot

/// A solid wallpaper of the display's size, or an error.
final class FakeWallpaper: WallpaperProviding, @unchecked Sendable {
    private let lock = NSLock()
    private var _requests: [CGDirectDisplayID] = []
    var requests: [CGDirectDisplayID] { lock.withLock { _requests } }
    var error: Error?
    let pointSize: CGSize
    /// What `desktopImageURL(for:)` gives (the Background panel).
    var desktopURL: URL?

    init(pointSize: CGSize = CGSize(width: 1440, height: 900)) {
        self.pointSize = pointSize
    }

    func wallpaper(for display: CGDirectDisplayID, scale: CGFloat) async throws -> CGImage {
        lock.withLock { _requests.append(display) }
        if let error { throw error }
        return solid(width: Int(pointSize.width * scale), height: Int(pointSize.height * scale), red: 0, green: 0, blue: 1)
    }

    @MainActor func desktopImageURL(for screen: NSScreen?) -> URL? { desktopURL }
}

private func solid(width: Int, height: Int, red: CGFloat, green: CGFloat, blue: CGFloat) -> CGImage {
    let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setFillColor(CGColor(srgbRed: red, green: green, blue: blue, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
    return ctx.makeImage()!
}

/// RGBA of one pixel, (0, 0) at the top left.
private func pixel(_ image: CGImage, x: Int, y: Int) -> [UInt8] {
    let w = image.width, h = image.height
    let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
    let p = ctx.data!.assumingMemoryBound(to: UInt8.self)
    let i = (y * w + x) * 4
    return [p[i], p[i + 1], p[i + 2], p[i + 3]]
}

final class WindowBackdropTests: XCTestCase {
    func testComposeSizeIsWindowPlusPadding() {
        let window = solid(width: 400, height: 300, red: 1, green: 0, blue: 0)
        let wallpaper = solid(width: 100, height: 100, red: 0, green: 0, blue: 1)
        let out = WindowBackdrop.compose(window: window, wallpaper: wallpaper, padding: 64, scale: 2)
        XCTAssertEqual(out.width, 400 + 128 * 2)
        XCTAssertEqual(out.height, 300 + 128 * 2)
    }

    func testComposeCentresTheWindow() {
        let window = solid(width: 40, height: 20, red: 1, green: 0, blue: 0)
        let wallpaper = solid(width: 300, height: 100, red: 0, green: 0, blue: 1)
        let out = WindowBackdrop.compose(window: window, wallpaper: wallpaper, padding: 10, scale: 1)
        XCTAssertEqual(pixel(out, x: out.width / 2, y: out.height / 2), [255, 0, 0, 255], "the window in the middle")
        XCTAssertEqual(pixel(out, x: 0, y: 0), [0, 0, 255, 255], "wallpaper in the corner")
        XCTAssertEqual(pixel(out, x: 9, y: 15), [0, 0, 255, 255], "padding on the left")
        XCTAssertEqual(pixel(out, x: 10, y: 15), [255, 0, 0, 255], "window from 10 in")
        XCTAssertEqual(pixel(out, x: out.width - 1, y: out.height - 1), [0, 0, 255, 255], "the wallpaper fills every edge")
    }

    func testCropFollowsTheWindowAndStaysOnTheDisplay() {
        let display = CGSize(width: 1440, height: 900)
        let middle = WindowBackdrop.cropRect(around: CGRect(x: 600, y: 400, width: 200, height: 100),
                                             size: CGSize(width: 328, height: 228), displaySize: display)
        XCTAssertEqual(middle, CGRect(x: 536, y: 336, width: 328, height: 228), "centred on the window")
        let corner = WindowBackdrop.cropRect(around: CGRect(x: 0, y: 0, width: 200, height: 100),
                                             size: CGSize(width: 328, height: 228), displaySize: display)
        XCTAssertEqual(corner.origin, .zero, "moved inside the display")
        let huge = WindowBackdrop.cropRect(around: CGRect(x: 0, y: 0, width: 1440, height: 900),
                                           size: CGSize(width: 1568, height: 1028), displaySize: display)
        XCTAssertEqual(huge, CGRect(origin: .zero, size: display), "never larger than the display")
        // Points to pixels on a 2x wallpaper.
        let wallpaper = solid(width: 2880, height: 1800, red: 0, green: 0, blue: 1)
        let piece = WindowBackdrop.crop(wallpaper, to: middle, displaySize: display)
        XCTAssertEqual(piece.width, 656); XCTAssertEqual(piece.height, 456)
    }
}

@MainActor
final class WindowWallpaperCaptureTests: XCTestCase {
    private var tmp: URL!
    private var suiteName: String!
    private var settings: AppSettings!
    private var capturer: FakeCapturer!
    private var selection: FakeSelection!
    private var presenter: FakePresenter!
    private var errors: FakeErrors!
    private var pasteboard: NSPasteboard!
    private var wallpaper: FakeWallpaper!
    private var coordinator: CaptureCoordinator!
    private var heldModifiers: NSEvent.ModifierFlags = []
    private let window = WindowInfo(id: 42, frame: CGRect(x: 100, y: 300, width: 10, height: 5), appName: "A", title: "T")

    override func setUp() async throws {
        tmp = try makeTempFolder("WindowWallpaperCaptureTests")
        suiteName = "WindowWallpaperCaptureTests.\(UUID().uuidString)"
        settings = AppSettings(defaults: UserDefaults(suiteName: suiteName)!)
        capturer = FakeCapturer()
        let permission = FakePermission(); permission.isGranted = true
        selection = FakeSelection()
        selection.result = .window(window)
        presenter = FakePresenter()
        errors = FakeErrors()
        pasteboard = makeTestPasteboard()
        wallpaper = FakeWallpaper()
        coordinator = CaptureCoordinator(
            capturer: capturer, permission: permission, permissionUI: FakePermissionUI(),
            selection: selection, presenter: presenter, errors: errors,
            store: CaptureStore(root: tmp), settings: settings,
            actions: CaptureActions(settings: settings, pasteboard: pasteboard, savePanel: FakeSavePanel()),
            currentDisplay: { (id: 1, frame: CGRect(x: 0, y: 0, width: 1440, height: 900)) },
            isControlDown: { false }, displays: FakeDisplays(), sound: FakeSound(),
            wallpaper: wallpaper,
            windowDisplay: { _ in (id: 1, frame: CGRect(x: 0, y: 0, width: 1440, height: 900)) },
            modifierFlags: { [unowned self] in self.heldModifiers })
    }

    override func tearDown() async throws {
        pasteboard.releaseGlobally()
        UserDefaults().removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: tmp)
    }

    private var captured: Capture? { presenter.presented.first }

    /// The fake window is 20×10 pixels at 2x; the default padding is 64 points.
    func testWithWallpaperPutsTheWindowOnIt() async throws {
        await coordinator.start(.window)
        XCTAssertEqual(wallpaper.requests, [1])
        let c = try XCTUnwrap(captured)
        XCTAssertEqual(c.pixelSize, CGSize(width: 20 + 128 * 2, height: 10 + 128 * 2))
        XCTAssertEqual(c.scale, 2)
        XCTAssertEqual(capturer.calls, [.window(id: 42, includeShadow: true)])
    }

    func testPaddingFollowsTheSlider() async throws {
        settings.windowPadding = 0                                           // 24 points
        await coordinator.start(.window)
        XCTAssertEqual(captured?.pixelSize, CGSize(width: 20 + 48 * 2, height: 10 + 48 * 2))
    }

    func testTransparentSettingSkipsTheBackdrop() async {
        settings.windowBackground = .transparent
        await coordinator.start(.window)
        XCTAssertEqual(wallpaper.requests, [], "the wallpaper is never asked for")
        XCTAssertEqual(captured?.pixelSize, CGSize(width: 20, height: 10))
    }

    func testShiftForcesTransparentForOneCapture() async {
        selection.modifiersAtEnd = [.shift]
        await coordinator.start(.window)
        XCTAssertEqual(wallpaper.requests, [])
        XCTAssertEqual(captured?.pixelSize, CGSize(width: 20, height: 10))
        XCTAssertEqual(settings.windowBackground, .wallpaper, "the setting itself is unchanged")
        XCTAssertEqual(capturer.calls, [.window(id: 42, includeShadow: true)], "Shift keeps the shadow")
    }

    func testOptionDropsTheShadowForOneCapture() async {
        selection.modifiersAtEnd = [.option]
        await coordinator.start(.window)
        XCTAssertEqual(capturer.calls, [.window(id: 42, includeShadow: false)])
        XCTAssertTrue(settings.windowShadow, "the setting itself is unchanged")
        XCTAssertEqual(wallpaper.requests, [1], "Option keeps the wallpaper")
    }

    func testModifiersCombineWithControl() async {
        selection.modifiersAtEnd = [.shift, .option, .control]
        selection.controlDownAtEnd = true
        await coordinator.start(.window, trigger: .shortcut(includesControl: false))
        XCTAssertEqual(capturer.calls, [.window(id: 42, includeShadow: false)])
        XCTAssertEqual(wallpaper.requests, [])
        XCTAssertEqual(presenter.presented.count, 0, "Control still copies only")
        XCTAssertNotNil(pasteboard.data(forType: .png))
    }

    func testModifiersHeldNowCountWhenTheSelectionDidNotReport() async {
        heldModifiers = [.option]
        await coordinator.start(.window)
        XCTAssertEqual(capturer.calls, [.window(id: 42, includeShadow: false)])
    }

    func testWallpaperFailureFallsBackToTransparent() async {
        wallpaper.error = CaptureError.failed("no wallpaper")
        await coordinator.start(.window)
        XCTAssertEqual(captured?.pixelSize, CGSize(width: 20, height: 10), "the capture is still produced")
        XCTAssertEqual(errors.messages, [], "and no error is shown")
    }

    func testAreaCapturesNeverGetAWallpaper() async {
        selection.result = .area(rect: CGRect(x: 100, y: 700, width: 200, height: 100), displayID: 1,
                                 screenFrame: CGRect(x: 0, y: 0, width: 1440, height: 900))
        await coordinator.start(.area)
        XCTAssertEqual(wallpaper.requests, [])
    }
}
