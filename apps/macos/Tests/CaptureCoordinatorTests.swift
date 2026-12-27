import AppKit
import ImageIO
import XCTest
@testable import NotBoringScreenshot

/// Records calls; can hold `windows()` or a capture on a continuation.
final class FakeCapturer: ScreenCapturer, @unchecked Sendable {
    enum Call: Equatable {
        case rect(CGRect, id: CGDirectDisplayID, showsCursor: Bool)
        case display(id: CGDirectDisplayID, showsCursor: Bool)
        case window(id: CGWindowID, includeShadow: Bool)
    }

    private let lock = NSLock()
    private var _calls: [Call] = []
    var calls: [Call] { lock.withLock { _calls } }
    var error: CaptureError?
    var windowsError: CaptureError?
    var windowList: [WindowInfo] = []

    var suspendWindows = false
    private var windowsContinuation: CheckedContinuation<[WindowInfo], Never>?
    private var pendingWindows: [WindowInfo]?

    var suspendCapture = false
    private var captureContinuations: [CheckedContinuation<Void, Never>] = []

    private func record(_ call: Call) async throws -> CapturedImage {
        lock.withLock { _calls.append(call) }
        if suspendCapture {
            await withCheckedContinuation { c in lock.withLock { captureContinuations.append(c) } }
        }
        if let error { throw error }
        return CapturedImage(image: makeTestImage(), scale: 2)
    }

    func resumeCaptures() {
        let pending = lock.withLock { () -> [CheckedContinuation<Void, Never>] in
            defer { captureContinuations = [] }
            return captureContinuations
        }
        pending.forEach { $0.resume() }
    }

    var hasSuspendedCapture: Bool { lock.withLock { !captureContinuations.isEmpty } }

    func captureRect(_ rect: CGRect, displayID: CGDirectDisplayID, showsCursor: Bool) async throws -> CapturedImage {
        try await record(.rect(rect, id: displayID, showsCursor: showsCursor))
    }

    func captureDisplay(_ displayID: CGDirectDisplayID, showsCursor: Bool) async throws -> CapturedImage {
        try await record(.display(id: displayID, showsCursor: showsCursor))
    }

    func captureWindow(_ windowID: CGWindowID, includeShadow: Bool) async throws -> CapturedImage {
        try await record(.window(id: windowID, includeShadow: includeShadow))
    }

    func windows() async throws -> [WindowInfo] {
        if let windowsError { throw windowsError }
        guard suspendWindows else { return windowList }
        return await withCheckedContinuation { c in
            lock.withLock {
                if let pending = pendingWindows {
                    pendingWindows = nil
                    c.resume(returning: pending)
                } else {
                    windowsContinuation = c
                }
            }
        }
    }

    func resumeWindows(with windows: [WindowInfo]) {
        let c = lock.withLock { () -> CheckedContinuation<[WindowInfo], Never>? in
            if let c = windowsContinuation {
                windowsContinuation = nil
                return c
            }
            pendingWindows = windows
            return nil
        }
        c?.resume(returning: windows)
    }
}

@MainActor
final class FakeSelection: SelectionProviding {
    /// Returned at once by `select`; nil means wait for `resolve`.
    var result: SelectionResult? = .cancelled
    private(set) var selectCount = 0
    private(set) var dismissCount = 0
    private(set) var setWindowsCount = 0
    private(set) var lastWindows: [WindowInfo]?
    var controlPressedSinceShown = false
    var controlDownAtEnd: Bool?
    var modifiersAtEnd: NSEvent.ModifierFlags?
    private var pending: CheckedContinuation<SelectionResult, Never>?
    private var enteredWaiters: [CheckedContinuation<Void, Never>] = []
    private var windowsWaiters: [CheckedContinuation<Void, Never>] = []

    func select(mode: SelectionMode) async -> SelectionResult {
        selectCount += 1
        enteredWaiters.forEach { $0.resume() }; enteredWaiters = []
        if let result { return result }
        return await withCheckedContinuation { pending = $0 }
    }

    func setWindows(_ windows: [WindowInfo]) {
        setWindowsCount += 1
        lastWindows = windows
        windowsWaiters.forEach { $0.resume() }; windowsWaiters = []
    }

    func dismiss() { dismissCount += 1 }

    func resolve(_ result: SelectionResult) {
        pending?.resume(returning: result)
        pending = nil
    }

    func waitUntilSelectEntered() async {
        if selectCount > 0 { return }
        await withCheckedContinuation { enteredWaiters.append($0) }
    }

    func waitUntilWindowsSet() async {
        if setWindowsCount > 0 { return }
        await withCheckedContinuation { windowsWaiters.append($0) }
    }
}

final class FakePresenter: CaptureDestinations {
    private(set) var presented: [Capture] = []
    private(set) var pinned: [Capture] = []
    private(set) var annotated: [Capture] = []
    private(set) var uploaded: [Capture] = []
    /// Every destination call, in order.
    private(set) var log: [String] = []
    var isCloudAvailable = false
    /// Runs as `present` is called, to look at what happened before it.
    var onPresent: ((Capture) -> Void)?
    func present(_ capture: Capture) { presented.append(capture); log.append("present"); onPresent?(capture) }
    func pin(_ capture: Capture) { pinned.append(capture); log.append("pin") }
    func annotate(_ capture: Capture) { annotated.append(capture); log.append("annotate") }
    func upload(_ capture: Capture) { uploaded.append(capture); log.append("upload") }
}

/// Counts shutter sounds instead of playing them.
@MainActor
final class FakeSound: SoundPlaying {
    private(set) var played: [ShutterSound] = []
    func play(_ sound: ShutterSound) { played.append(sound) }
}

final class FakeErrors: ErrorPresenting {
    private(set) var messages: [String] = []
    func show(_ message: String) { messages.append(message) }
}

final class FakeDisplays: DisplayIdentifying {
    var connected: [CGDirectDisplayID: (uuid: String, frame: CGRect)] = [1: ("D1", CGRect(x: 0, y: 0, width: 1440, height: 900))]
    func uuid(for id: CGDirectDisplayID) -> String? { connected[id]?.uuid }
    func displayID(forUUID uuid: String) -> CGDirectDisplayID? { connected.first { $0.value.uuid == uuid }?.key }
    func frame(for id: CGDirectDisplayID) -> CGRect? { connected[id]?.frame }
}

final class FakePermissionUI: PermissionPresenting {
    private(set) var showCount = 0
    func showPermissions() { showCount += 1 }
}

@MainActor
final class CaptureCoordinatorTests: XCTestCase {
    private var tmp: URL!
    private var suiteName: String!
    private var settings: AppSettings!
    private var capturer: FakeCapturer!
    private var permission: FakePermission!
    private var permissionUI: FakePermissionUI!
    private var selection: FakeSelection!
    private var presenter: FakePresenter!
    private var errors: FakeErrors!
    private var pasteboard: NSPasteboard!
    private var coordinator: CaptureCoordinator!
    private var controlDown = false
    private var displays: FakeDisplays!
    private var sound: FakeSound!
    private let w1 = WindowInfo(id: 7, frame: CGRect(x: 0, y: 0, width: 100, height: 100), appName: "A", title: "T")

    override func setUp() async throws {
        tmp = try makeTempFolder("CaptureCoordinatorTests")
        suiteName = "CaptureCoordinatorTests.\(UUID().uuidString)"
        settings = AppSettings(defaults: UserDefaults(suiteName: suiteName)!)
        settings.saveFolder = tmp
        capturer = FakeCapturer()
        permission = FakePermission(); permission.isGranted = true
        permissionUI = FakePermissionUI()
        selection = FakeSelection()
        presenter = FakePresenter()
        errors = FakeErrors()
        pasteboard = makeTestPasteboard()
        displays = FakeDisplays()
        sound = FakeSound()
        let actions = CaptureActions(settings: settings, pasteboard: pasteboard, savePanel: FakeSavePanel())
        coordinator = CaptureCoordinator(
            capturer: capturer, permission: permission, permissionUI: permissionUI,
            selection: selection, presenter: presenter, errors: errors,
            store: CaptureStore(root: tmp.appendingPathComponent("Captures")), settings: settings, actions: actions,
            currentDisplay: { (id: 1, frame: CGRect(x: 0, y: 0, width: 1440, height: 900)) },
            isControlDown: { [unowned self] in self.controlDown },
            displays: displays, sound: sound)
    }

    override func tearDown() async throws {
        pasteboard.releaseGlobally()
        UserDefaults().removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: tmp)
    }

    // MARK: Scrolling capture

    private func makeScrolling() -> FakeScrolling {
        let scrolling = FakeScrolling()
        coordinator = CaptureCoordinator(
            capturer: capturer, permission: permission, permissionUI: permissionUI, selection: selection, presenter: presenter, errors: errors,
            store: CaptureStore(root: tmp.appendingPathComponent("Captures")), settings: settings,
            actions: CaptureActions(settings: settings, pasteboard: pasteboard, savePanel: FakeSavePanel()),
            currentDisplay: { (id: 1, frame: CGRect(x: 0, y: 0, width: 1440, height: 900)) }, displays: displays, sound: sound, scrolling: scrolling)
        return scrolling
    }

    func testAScrollingCaptureGoesWhereEveryCaptureGoes() async throws {
        let scrolling = makeScrolling()
        scrolling.image = CapturedImage(image: makeTestImage(width: 20, height: 400), scale: 2)
        var heard: [Capture] = []
        coordinator.onCaptured = { capture, _ in heard.append(capture) }
        settings.copyAfterCapture = true
        settings.playSounds = true
        await coordinator.startScrolling()
        let capture = try XCTUnwrap(presenter.presented.first)
        XCTAssertEqual(heard.map(\.id), [capture.id])
        XCTAssertEqual(capture.pixelSize, CGSize(width: 20, height: 400))
        XCTAssertEqual(capture.scale, 2)
        XCTAssertEqual(capture.displayID, 1)
        XCTAssertEqual(capture.kind, .area)
        XCTAssertNil(capture.screenRect, "it is longer than the area it came from")
        XCTAssertTrue(FileManager.default.fileExists(atPath: capture.fileURL.path))
        XCTAssertNotNil(pasteboard.data(forType: .png))
        XCTAssertEqual(sound.played.count, 1)
    }

    /// One border around the whole, not one for each piece.
    func testAScrollingCaptureIsPostProcessedOnce() async throws {
        let scrolling = makeScrolling()
        let plain = makeTestImage(width: 20, height: 400)
        scrolling.image = CapturedImage(image: plain, scale: 2)
        settings.addBorder = true
        await coordinator.startScrolling()
        let url = try XCTUnwrap(presenter.presented.first).fileURL
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        let kept = try pixels(of: XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil)))
        XCTAssertEqual(kept, try pixels(of: CapturePostProcessor.process(CapturedImage(image: plain, scale: 2), PostProcessOptions(settings: settings)).image))
        XCTAssertNotEqual(kept, try pixels(of: plain))
    }

    private func pixels(of image: CGImage) throws -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let context = try XCTUnwrap(CGContext(data: &bytes, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
                                              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return bytes
    }

    func testAScrollingCaptureThatWasLeftGivesNothing() async {
        let scrolling = makeScrolling()
        await coordinator.startScrolling()
        XCTAssertEqual(scrolling.count, 1)
        XCTAssertEqual(presenter.presented.count, 0)
        XCTAssertEqual(sound.played.count, 0)
        XCTAssertEqual(errors.messages, [])
    }

    func testAScrollingCaptureThatCannotStartSaysWhy() async {
        let scrolling = makeScrolling()
        scrolling.error = CaptureError.failed("Too large")
        await coordinator.startScrolling()
        XCTAssertEqual(errors.messages, ["Too large"])
        scrolling.error = CaptureError.permissionDenied
        await coordinator.startScrolling()
        XCTAssertEqual(permissionUI.showCount, 1)
    }

    /// They would fight over the overlay and Esc.
    func testNothingElseIsCapturedMeanwhile() async {
        let scrolling = makeScrolling()
        let gate = Gate()
        scrolling.whileCapturing = { await gate.wait() }
        let task = Task { await coordinator.startScrolling() }
        await eventually("never began") { scrolling.count == 1 }
        await coordinator.start(.fullscreen)
        await coordinator.startScrolling()
        XCTAssertEqual(capturer.calls, [])
        XCTAssertEqual(scrolling.count, 1)
        await gate.open()
        await task.value
        await coordinator.start(.fullscreen)
        XCTAssertEqual(capturer.calls.count, 1)
    }

    func testNoPermissionShowsPermissionWindowAndCapturesNothing() async {
        permission.isGranted = false; await coordinator.start(.fullscreen)
        XCTAssertEqual(permissionUI.showCount, 1); XCTAssertEqual(capturer.calls, [])
    }

    func testNoPermissionDoesNotShowTheSelectionOverlay() async {
        permission.isGranted = false; await coordinator.start(.area)
        XCTAssertEqual(selection.selectCount, 0); XCTAssertEqual(permissionUI.showCount, 1)
    }

    func testFullscreenCapturesCurrentDisplayWritesFileAndPresents() async {
        await coordinator.start(.fullscreen)
        XCTAssertEqual(capturer.calls, [.display(id: 1, showsCursor: false)])
        XCTAssertEqual(presenter.presented.count, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: presenter.presented[0].fileURL.path))
        XCTAssertEqual(presenter.presented[0].kind, .fullscreen)
        XCTAssertEqual(presenter.presented[0].pixelSize, CGSize(width: 20, height: 10))
        XCTAssertEqual(presenter.presented[0].scale, 2)
    }

    /// A capture scaled to 1x is 1x everywhere that reads
    /// the capture (file, name, thumbnail, pin and editor sizes), and keeps
    /// its size in points.
    func testScaleTo1xReachesEveryConsumer() async throws {
        settings.scaleRetinaTo1x = true
        await coordinator.start(.fullscreen)
        let c = try XCTUnwrap(presenter.presented.first)
        XCTAssertEqual(c.scale, 1)
        XCTAssertEqual(c.pixelSize, CGSize(width: 10, height: 5))
        XCTAssertEqual(c.pointSize, CGSize(width: 10, height: 5), "same size in points as the 2x capture")
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(c.fileURL as CFURL, nil))
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        XCTAssertEqual(properties?[kCGImagePropertyPixelWidth] as? Int, 10)
        XCTAssertEqual((properties?[kCGImagePropertyDPIWidth] as? NSNumber)?.doubleValue, 72)
        let actions = CaptureActions(settings: settings, pasteboard: pasteboard, savePanel: FakeSavePanel())
        XCTAssertFalse(actions.suggestedName(for: c).contains("@2x"))
    }

    func testRetinaCaptureStays2xWhenNotScaled() async throws {
        await coordinator.start(.fullscreen)
        let c = try XCTUnwrap(presenter.presented.first)
        XCTAssertEqual(c.scale, 2)
        let actions = CaptureActions(settings: settings, pasteboard: pasteboard, savePanel: FakeSavePanel())
        XCTAssertTrue(actions.suggestedName(for: c).hasSuffix("@2x.png"))
    }

    func testFullscreenUsesCursorSetting() async {
        settings.showCursorInFullscreen = true
        await coordinator.start(.fullscreen)
        XCTAssertEqual(capturer.calls, [.display(id: 1, showsCursor: true)])
    }

    func testAreaConvertsSelectionToDisplayLocalRect() async {   // selection global (100,700,200,100) on screen 1440x900 at origin
        selection.result = .area(rect: CGRect(x: 100, y: 700, width: 200, height: 100), displayID: 1, screenFrame: CGRect(x: 0, y: 0, width: 1440, height: 900))
        await coordinator.start(.area)
        XCTAssertEqual(capturer.calls, [.rect(CGRect(x: 100, y: 100, width: 200, height: 100), id: 1, showsCursor: false)])
        XCTAssertEqual(presenter.presented[0].screenRect, CGRect(x: 100, y: 700, width: 200, height: 100))
        XCTAssertEqual(selection.dismissCount, 1)
    }

    func testWindowUsesShadowSetting() async {
        settings.windowShadow = false; selection.result = .window(WindowInfo(id: 42, frame: .zero, appName: "A", title: "T"))
        await coordinator.start(.window)
        XCTAssertEqual(capturer.calls, [.window(id: 42, includeShadow: false)])
    }

    func testOverlayIsShownBeforeTheWindowListArrives() async {            // the spec's anti-goal: no lag before the overlay
        selection.result = nil                                              // select waits for resolve
        capturer.suspendWindows = true                                      // windows() waits on a continuation
        let task = Task { await coordinator.start(.area) }
        await selection.waitUntilSelectEntered()                            // must not hang
        XCTAssertEqual(selection.setWindowsCount, 0)
        capturer.resumeWindows(with: [w1]); await selection.waitUntilWindowsSet()
        XCTAssertEqual(selection.lastWindows, [w1])
        selection.resolve(.cancelled); await task.value
    }

    func testWindowListFailureStillAllowsAreaSelection() async {
        capturer.windowsError = .failed("no list")
        selection.result = .area(rect: CGRect(x: 0, y: 0, width: 50, height: 50), displayID: 1, screenFrame: CGRect(x: 0, y: 0, width: 1440, height: 900))
        await coordinator.start(.area)
        XCTAssertEqual(capturer.calls, [.rect(CGRect(x: 0, y: 850, width: 50, height: 50), id: 1, showsCursor: false)])
        XCTAssertEqual(presenter.presented.count, 1); XCTAssertEqual(errors.messages.count, 0)
    }

    func testCancelledSelectionDoesNothing() async {
        selection.result = .cancelled; await coordinator.start(.area)
        XCTAssertEqual(capturer.calls, []); XCTAssertEqual(presenter.presented.count, 0); XCTAssertEqual(errors.messages.count, 0)
        XCTAssertEqual(selection.dismissCount, 1)
    }

    func testPermissionRevokedMidSessionShowsPermissionWindow() async {
        capturer.error = .permissionDenied; await coordinator.start(.fullscreen)
        XCTAssertEqual(permissionUI.showCount, 1); XCTAssertEqual(presenter.presented.count, 0)
        XCTAssertEqual(errors.messages.count, 0)
    }

    func testPermissionRevokedDuringAreaCaptureDismissesOverlay() async {
        selection.result = .area(rect: CGRect(x: 0, y: 0, width: 10, height: 10), displayID: 1, screenFrame: CGRect(x: 0, y: 0, width: 100, height: 100))
        capturer.error = .permissionDenied; await coordinator.start(.area)
        XCTAssertEqual(selection.dismissCount, 1); XCTAssertEqual(permissionUI.showCount, 1)
    }

    func testCaptureFailureDismissesSelectionAndShowsError() async {
        selection.result = .area(rect: CGRect(x: 0, y: 0, width: 10, height: 10), displayID: 1, screenFrame: CGRect(x: 0, y: 0, width: 100, height: 100))
        capturer.error = .failed("boom"); await coordinator.start(.area)
        XCTAssertEqual(selection.dismissCount, 1); XCTAssertEqual(errors.messages.count, 1); XCTAssertEqual(presenter.presented.count, 0)
    }

    func testAfterCaptureSettingsAreHonoured() async {
        settings.showOverlayAfterCapture = false; settings.copyAfterCapture = true
        await coordinator.start(.fullscreen)
        XCTAssertEqual(presenter.presented.count, 0); XCTAssertNotNil(pasteboard.data(forType: .png))
    }

    func testSaveAfterCaptureWritesIntoSaveFolder() async throws {
        settings.saveAfterCapture = true
        await coordinator.start(.fullscreen)
        let files = try FileManager.default.contentsOfDirectory(atPath: tmp.path).filter { $0.hasPrefix("Screenshot ") }
        XCTAssertEqual(files.count, 1)
    }

    func testSaveAfterCapturePresentsTheSavedLocation() async throws {
        settings.saveAfterCapture = true
        await coordinator.start(.fullscreen)
        let presented = try XCTUnwrap(presenter.presented.first)
        let saved = try XCTUnwrap(presented.savedURL, "the thumbnail must know where the capture was saved")
        XCTAssertEqual(saved.deletingLastPathComponent().standardizedFileURL, tmp.standardizedFileURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: saved.path))
    }

    func testControlHeldCopiesAndShowsNoThumbnail() async throws {
        controlDown = true
        settings.saveAfterCapture = true
        selection.result = .area(rect: CGRect(x: 0, y: 0, width: 50, height: 50), displayID: 1, screenFrame: CGRect(x: 0, y: 0, width: 1440, height: 900))
        await coordinator.start(.area)
        XCTAssertEqual(presenter.presented.count, 0)
        XCTAssertNotNil(pasteboard.data(forType: .png))
        let saved = try FileManager.default.contentsOfDirectory(atPath: tmp.path).filter { $0.hasPrefix("Screenshot ") }
        XCTAssertEqual(saved, [], "copy only, whatever the after-capture settings say")
        let stored = try FileManager.default.contentsOfDirectory(atPath: tmp.appendingPathComponent("Captures").path)
        XCTAssertEqual(stored.count, 1, "the file still goes through the store")
    }

    func testControlHeldForFullscreenCopies() async {
        controlDown = true
        await coordinator.start(.fullscreen)
        XCTAssertEqual(presenter.presented.count, 0); XCTAssertNotNil(pasteboard.data(forType: .png))
    }

    private static let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)

    func testShortcutWithoutControlAndControlHeldCopiesOnly() async {
        controlDown = true
        selection.result = .area(rect: CGRect(x: 0, y: 0, width: 50, height: 50), displayID: 1, screenFrame: Self.screen)
        await coordinator.start(.area, trigger: .shortcut(includesControl: false))
        XCTAssertEqual(presenter.presented.count, 0); XCTAssertNotNil(pasteboard.data(forType: .png))
    }

    func testShortcutWithControlStillHeldIsANormalCapture() async {
        controlDown = true
        selection.controlPressedSinceShown = false
        selection.result = .area(rect: CGRect(x: 0, y: 0, width: 50, height: 50), displayID: 1, screenFrame: Self.screen)
        await coordinator.start(.area, trigger: .shortcut(includesControl: true))
        XCTAssertEqual(presenter.presented.count, 1, "the shortcut's own Control is not a request to copy")
        XCTAssertNil(pasteboard.data(forType: .png))
    }

    func testShortcutWithControlForFullscreenIsANormalCapture() async {
        controlDown = true
        await coordinator.start(.fullscreen, trigger: .shortcut(includesControl: true))
        XCTAssertEqual(presenter.presented.count, 1); XCTAssertNil(pasteboard.data(forType: .png))
    }

    func testShortcutWithControlThenAFreshControlPressCopiesOnly() async {
        controlDown = true
        selection.controlPressedSinceShown = true
        selection.result = .window(w1)
        await coordinator.start(.window, trigger: .shortcut(includesControl: true))
        XCTAssertEqual(presenter.presented.count, 0); XCTAssertNotNil(pasteboard.data(forType: .png))
    }

    func testMenuCaptureWithControlCopiesOnly() async {
        controlDown = true
        selection.result = .area(rect: CGRect(x: 0, y: 0, width: 50, height: 50), displayID: 1, screenFrame: Self.screen)
        await coordinator.start(.area, trigger: .menu)
        XCTAssertEqual(presenter.presented.count, 0); XCTAssertNotNil(pasteboard.data(forType: .png))
    }

    func testPreviousAreaFromAControlShortcutIsANormalCapture() async {
        selection.result = .area(rect: CGRect(x: 100, y: 700, width: 200, height: 100), displayID: 1, screenFrame: Self.screen)
        await coordinator.start(.area)
        controlDown = true
        await coordinator.startPreviousArea(trigger: .shortcut(includesControl: true))
        XCTAssertEqual(presenter.presented.count, 2); XCTAssertNil(pasteboard.data(forType: .png))
    }

    func testControlTrackerCountsOnlyAPressThatBeganAfterTheOverlay() {
        var held = ControlPressTracker(controlDownAtStart: true)
        held.update(controlDown: true)                 // another modifier changed; Control still from the shortcut
        XCTAssertFalse(held.isFreshPress)
        held.update(controlDown: false)
        XCTAssertFalse(held.isFreshPress)
        held.update(controlDown: true)
        XCTAssertTrue(held.isFreshPress, "released, then pressed again")
        held.update(controlDown: true)
        XCTAssertTrue(held.isFreshPress)
        held.update(controlDown: false)
        XCTAssertFalse(held.isFreshPress, "released before the capture")

        var fresh = ControlPressTracker(controlDownAtStart: false)
        fresh.update(controlDown: true)
        XCTAssertTrue(fresh.isFreshPress)
    }

    func testSelectionOverlayTracksControlPresses() {
        let overlay = SelectionOverlayController(screens: { [] }, cancelKey: FakeCancelKey())
        XCTAssertFalse(overlay.controlPressedSinceShown)
        overlay.modifiersChanged(controlDown: true)
        XCTAssertTrue(overlay.controlPressedSinceShown)
        overlay.modifiersChanged(controlDown: false)
        XCTAssertFalse(overlay.controlPressedSinceShown)
    }

    func testControlReleasedRightAfterTheMouseUpStillCopiesOnly() async {
        controlDown = false                             // already up when the coordinator resumes
        selection.controlDownAtEnd = true               // but it was down on the mouse-up
        selection.result = .area(rect: CGRect(x: 0, y: 0, width: 50, height: 50), displayID: 1, screenFrame: Self.screen)
        await coordinator.start(.area, trigger: .shortcut(includesControl: false))
        XCTAssertEqual(presenter.presented.count, 0, "no card for a copy-only capture")
        XCTAssertNotNil(pasteboard.data(forType: .png))
    }

    func testControlPressedOnlyAfterTheMouseUpIsANormalCapture() async {
        controlDown = true
        selection.controlDownAtEnd = false
        selection.result = .area(rect: CGRect(x: 0, y: 0, width: 50, height: 50), displayID: 1, screenFrame: Self.screen)
        await coordinator.start(.area, trigger: .shortcut(includesControl: false))
        XCTAssertEqual(presenter.presented.count, 1); XCTAssertNil(pasteboard.data(forType: .png))
    }

    func testCopyShortcutCopiesOnlyEvenWithControlReleased() async {
        controlDown = false
        selection.controlDownAtEnd = false
        selection.result = .area(rect: CGRect(x: 0, y: 0, width: 50, height: 50), displayID: 1, screenFrame: Self.screen)
        await coordinator.start(.area, trigger: .copyShortcut)
        XCTAssertEqual(presenter.presented.count, 0); XCTAssertNotNil(pasteboard.data(forType: .png))
    }

    func testCopyShortcutForFullscreenAndPreviousAreaCopiesOnly() async {
        await coordinator.start(.fullscreen, trigger: .copyShortcut)
        XCTAssertEqual(presenter.presented.count, 0); XCTAssertNotNil(pasteboard.data(forType: .png))
        pasteboard.clearContents()
        selection.result = .area(rect: CGRect(x: 100, y: 700, width: 200, height: 100), displayID: 1, screenFrame: Self.screen)
        await coordinator.start(.area)
        XCTAssertEqual(presenter.presented.count, 1)
        await coordinator.startPreviousArea(trigger: .copyShortcut)
        XCTAssertEqual(presenter.presented.count, 1, "no second card"); XCTAssertNotNil(pasteboard.data(forType: .png))
    }

    func testOverlayReportsControlFromTheMouseUp() async {
        let overlay = SelectionOverlayController(screens: { [] }, cancelKey: FakeCancelKey())
        let frame = Self.screen
        async let result = overlay.select(mode: .area)
        await Task.yield()
        overlay.mouseDown(at: CGPoint(x: 100, y: 100), screenFrame: frame, displayID: 1, controlDown: true)
        overlay.mouseDragged(to: CGPoint(x: 300, y: 260))
        overlay.mouseUp(controlDown: true)
        guard case .area = await result else { return XCTFail("expected an area") }
        XCTAssertEqual(overlay.controlDownAtEnd, true)
        XCTAssertTrue(overlay.controlPressedSinceShown, "a press seen only through mouse events still counts")
    }

    func testWithoutControlBehaviourIsUnchanged() async {
        controlDown = false
        await coordinator.start(.fullscreen)
        XCTAssertEqual(presenter.presented.count, 1); XCTAssertNil(pasteboard.data(forType: .png))
    }

    func testPreviousAreaRepeatsTheSameDisplayLocalRectWithoutAnOverlay() async {
        selection.result = .area(rect: CGRect(x: 100, y: 700, width: 200, height: 100), displayID: 1, screenFrame: CGRect(x: 0, y: 0, width: 1440, height: 900))
        await coordinator.start(.area)
        XCTAssertTrue(coordinator.canCapturePreviousArea)
        await coordinator.startPreviousArea()
        let rect = CaptureCoordinatorTests.local
        XCTAssertEqual(capturer.calls, [.rect(rect, id: 1, showsCursor: false), .rect(rect, id: 1, showsCursor: false)])
        XCTAssertEqual(selection.selectCount, 1, "no overlay the second time")
        XCTAssertEqual(presenter.presented.count, 2)
        XCTAssertEqual(presenter.presented[1].screenRect, CGRect(x: 100, y: 700, width: 200, height: 100))
    }

    private static let local = CGRect(x: 100, y: 100, width: 200, height: 100)

    func testPreviousAreaDoesNothingWithoutOne() async {
        XCTAssertFalse(coordinator.canCapturePreviousArea)
        await coordinator.startPreviousArea()
        XCTAssertEqual(capturer.calls, []); XCTAssertEqual(errors.messages, [])
    }

    func testPreviousAreaIsUnavailableWhenItsDisplayIsGone() async {
        selection.result = .area(rect: CGRect(x: 0, y: 0, width: 50, height: 50), displayID: 1, screenFrame: CGRect(x: 0, y: 0, width: 1440, height: 900))
        await coordinator.start(.area)
        displays.connected = [:]
        XCTAssertFalse(coordinator.canCapturePreviousArea)
        await coordinator.startPreviousArea()
        XCTAssertEqual(capturer.calls.count, 1)
    }

    func testPreviousAreaIsRememberedAcrossLaunches() async {
        selection.result = .area(rect: CGRect(x: 0, y: 0, width: 50, height: 50), displayID: 1, screenFrame: CGRect(x: 0, y: 0, width: 1440, height: 900))
        await coordinator.start(.area)
        let reloaded = AppSettings(defaults: UserDefaults(suiteName: suiteName)!)
        XCTAssertEqual(reloaded.previousArea?.displayUUID, "D1")
        XCTAssertEqual(reloaded.previousArea?.localRect, CGRect(x: 0, y: 850, width: 50, height: 50))
    }

    func testSecondStartWhileInFlightIsIgnored() async {
        capturer.suspendCapture = true
        let first = Task { await coordinator.start(.fullscreen) }
        while !capturer.hasSuspendedCapture { await Task.yield() }
        await coordinator.start(.fullscreen)
        capturer.resumeCaptures(); await first.value
        XCTAssertEqual(capturer.calls.count, 1); XCTAssertEqual(presenter.presented.count, 1)
    }

    func testCanCaptureAgainAfterAFailure() async {
        capturer.error = .failed("boom"); await coordinator.start(.fullscreen)
        capturer.error = nil; await coordinator.start(.fullscreen)
        XCTAssertEqual(capturer.calls.count, 2); XCTAssertEqual(presenter.presented.count, 1)
    }

    // MARK: Settings › General: sounds and after-capture actions

    private func savedFiles() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: tmp.path)) ?? []).filter { $0.hasSuffix(".png") }
    }

    func testShutterPlaysOncePerCaptureWhenEnabled() async {
        settings.playSounds = true
        settings.shutterSound = .glass
        await coordinator.start(.fullscreen)
        XCTAssertEqual(sound.played, [.glass])
        selection.result = .cancelled
        await coordinator.start(.area)
        XCTAssertEqual(sound.played, [.glass], "a cancelled selection takes no picture")
        controlDown = true
        await coordinator.start(.fullscreen)
        XCTAssertEqual(sound.played, [.glass, .glass], "copy-only captures make the sound too")
    }

    func testNoSoundWhenDisabled() async {
        settings.playSounds = false
        await coordinator.start(.fullscreen)
        XCTAssertEqual(sound.played, [])
    }

    func testAfterCaptureRunsEveryCheckedAction() async {
        settings.saveAfterCapture = true
        settings.copyAfterCapture = true
        settings.showOverlayAfterCapture = true
        var seenAtPresent: (saved: Bool, copied: Bool)?
        presenter.onPresent = { [unowned self] capture in
            seenAtPresent = (capture.savedURL != nil && !self.savedFiles().isEmpty,
                             self.pasteboard.data(forType: .png) != nil)
        }
        await coordinator.start(.fullscreen)
        XCTAssertEqual(presenter.log, ["present"])
        XCTAssertEqual(seenAtPresent?.saved, true, "saved before the thumbnail")
        XCTAssertEqual(seenAtPresent?.copied, true, "copied before the thumbnail")
        XCTAssertEqual(savedFiles().count, 1)
    }

    func testPinReplacesTheThumbnail() async {
        settings.showOverlayAfterCapture = true
        settings.pinAfterCapture = true
        await coordinator.start(.fullscreen)
        XCTAssertEqual(presenter.log, ["pin"])
        XCTAssertEqual(presenter.presented.count, 0)
    }

    func testAnnotateOpensTheEditorAlongsideTheOverlay() async {
        settings.showOverlayAfterCapture = true
        settings.annotateAfterCapture = true
        await coordinator.start(.fullscreen)
        XCTAssertEqual(presenter.log, ["present", "annotate"])
        settings.pinAfterCapture = true
        await coordinator.start(.fullscreen)
        XCTAssertEqual(presenter.log, ["present", "annotate", "pin", "annotate"])
    }

    func testOnlyDispositionIgnoresTheSettings() async {
        for setting in AfterCaptureAction.allCases.compactMap(\.setting) { settings[keyPath: setting] = true }
        presenter.isCloudAvailable = true
        await coordinator.start(.fullscreen, disposition: .only(.save))
        XCTAssertEqual(presenter.log, [])
        XCTAssertEqual(savedFiles().count, 1)
        XCTAssertNil(pasteboard.data(forType: .png), "not copied")
        await coordinator.start(.fullscreen, disposition: .only(.pin))
        XCTAssertEqual(presenter.log, ["pin"])
    }

    /// "Capture Area & Upload", and an after-capture Upload without the
    /// overlay: the capture is uploaded and no card is presented, so how the
    /// upload ends is told by a notice (`UploadNoticeTests`).
    func testAnUploadWithoutTheOverlayPresentsNoCard() async {
        presenter.isCloudAvailable = true
        await coordinator.start(.fullscreen, disposition: .only(.upload))
        XCTAssertEqual(presenter.log, ["upload"])
        settings.uploadAfterCapture = true
        settings.showOverlayAfterCapture = false
        await coordinator.start(.fullscreen)
        XCTAssertEqual(presenter.log, ["upload", "upload"])
    }

    func testUploadRunsOnlyWithCloud() async {
        settings.uploadAfterCapture = true
        settings.showOverlayAfterCapture = false
        await coordinator.start(.fullscreen)
        XCTAssertEqual(presenter.uploaded.count, 0, "a stored Upload is ignored while uploads do not work")
        presenter.isCloudAvailable = true
        await coordinator.start(.fullscreen)
        XCTAssertEqual(presenter.uploaded.count, 1)
        XCTAssertEqual(AfterCaptureAction.rows(isCloudAvailable: false).map(\.title),
                       ["Show Quick Access Overlay", "Copy file to clipboard", "Save", "Open Annotate tool", "Pin to the screen",
                        "Open Video Editor"])
        XCTAssertEqual(AfterCaptureAction.rows(isCloudAvailable: true).count, 7)
    }

    func testControlHeldStillCopiesOnly() async {
        for setting in AfterCaptureAction.allCases.compactMap(\.setting) { settings[keyPath: setting] = true }
        controlDown = true
        await coordinator.start(.fullscreen)
        XCTAssertEqual(presenter.log, [], "no thumbnail, pin or editor")
        XCTAssertTrue(savedFiles().isEmpty, "no file written")
        XCTAssertNotNil(pasteboard.data(forType: .png))
        controlDown = false
        await coordinator.start(.fullscreen, trigger: .copyShortcut, disposition: .only(.pin))
        XCTAssertEqual(presenter.log, [], "the copy chord wins over any disposition")
    }
}
