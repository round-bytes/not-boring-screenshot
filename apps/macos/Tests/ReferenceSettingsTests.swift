import AVFoundation
import XCTest
@testable import NotBoringScreenshot

/// Settings the reference has: the crosshair while ⌘ is held, UTC names, taking
/// the system's screenshot keys, keystrokes at the top, sound on one track.
@MainActor
final class ReferenceSettingsTests: XCTestCase {
    private var suiteName: String!
    private var settings: AppSettings!
    private var folder: URL!

    override func setUp() async throws {
        suiteName = "ReferenceSettingsTests.\(UUID().uuidString)"
        settings = AppSettings(defaults: UserDefaults(suiteName: suiteName)!)
        folder = try makeTempFolder("ReferenceSettings")
    }

    override func tearDown() async throws {
        UserDefaults().removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: folder)
    }

    private func reloaded() -> AppSettings { AppSettings(defaults: UserDefaults(suiteName: suiteName)!) }

    func testTheCrosshairCanShowOnlyWhileCommandIsHeld() async {
        settings.crosshairMode = .command
        XCTAssertEqual(reloaded().crosshairMode, .command)
        let overlay = SelectionOverlayController(screens: { [] }, cancelKey: FakeCancelKey(), settings: settings)
        let selecting = Task { await overlay.select(mode: .area) }
        await Task.yield()
        let point = CGPoint(x: 300, y: 400)
        overlay.modifiersChanged(controlDown: false, commandDown: false)
        overlay.mouseMoved(to: point)
        XCTAssertNil(overlay.guideLinePoint)
        overlay.modifiersChanged(controlDown: false, commandDown: true)
        XCTAssertEqual(overlay.guideLinePoint, point)
        overlay.mouseMoved(to: point, commandDown: false)
        XCTAssertNil(overlay.guideLinePoint, "let go, and the lines go")
        overlay.cancel()
        _ = await selecting.value
    }

    func testNamesCanBeInUTC() {
        let moment = Date(timeIntervalSince1970: 0)
        let capture = Capture(id: UUID(), fileURL: folder.appendingPathComponent("a.png"), pixelSize: CGSize(width: 20, height: 10), scale: 1,
                              kind: .area, screenRect: nil, displayID: 1, createdAt: moment, savedURL: nil)
        settings.nameTemplate = "{year}-{month}-{day} {hour}.{minute}"
        settings.usesUTCInNames = true
        XCTAssertEqual(CaptureNames(settings: settings).name(for: capture), "1970-01-01 00.00")
        XCTAssertTrue(reloaded().usesUTCInNames)
    }

    func testTheSystemKeysCanBeTakenFromTheSettings() {
        let store = FakeShortcutStore(), system = FakeSystemShortcuts(), permission = FakePermission()
        let model = OnboardingModel(permission: permission, settings: settings, shortcuts: store, systemShortcuts: system)
        XCTAssertFalse(model.takeSystemKeys(), "macOS still holds them")
        XCTAssertTrue(settings.wantsSystemShortcuts, "the app waits for them")
        system.state = SystemShortcutState(fullscreenFree: true, areaFree: true, allInOneFree: true)
        XCTAssertTrue(model.takeSystemKeys())
        XCTAssertEqual(store.shortcut(for: .captureArea), SystemScreenshotKey.area.shortcut)
        XCTAssertFalse(settings.wantsSystemShortcuts)
        model.stopPolling()
    }

    func testKeystrokesCanShowAtTheTop() {
        let area = CGRect(x: 100, y: 200, width: 800, height: 400), size = CGSize(width: 90, height: 50)
        let inset = ChromeDrawing.keystrokesMargin(in: area), top = 600 - inset - 50
        XCTAssertEqual(KeystrokesPanel.frame(size: size, area: area, position: .topLeft).origin, CGPoint(x: 100 + inset, y: top))
        XCTAssertEqual(KeystrokesPanel.frame(size: size, area: area, position: .topCenter).origin, CGPoint(x: 455, y: top))
        XCTAssertEqual(KeystrokesPanel.frame(size: size, area: area, position: .topRight).origin, CGPoint(x: 900 - inset - 90, y: top))
    }

    func testTheKeystrokeLookIsKept() {
        XCTAssertTrue(settings.keystrokeStyle.blursBackground, "as before")
        settings.keystrokeStyle.blursBackground = false
        settings.keystrokeStyle.position = .topRight
        XCTAssertFalse(reloaded().keystrokeStyle.blursBackground)
        XCTAssertEqual(reloaded().keystrokeStyle.position, .topRight)
    }

    func testTheSoundCanBePutOnOneTrack() async throws {
        let movie = folder.appendingPathComponent("movie.mp4")
        try await TestMedia.film(to: movie, (0..<10).map { (Double($0) / 10, .grey) }, seconds: 1,
                                 sounds: [.computer: [(0, 0.5)], .microphone: [(0, 0.5)]])
        try await MovieExporter.mergeSound(in: movie, isMono: false)
        let sounds = try await TestMedia.sound(of: movie)
        XCTAssertEqual(sounds.count, 1)
        XCTAssertEqual(sounds.first?.count, 2, "still stereo")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["movie.mp4"], "nothing left beside it")
    }

    func testTheNewSizesAreThere() {
        XCTAssertEqual(VideoResolution.allCases.last?.maxHeight, 480)
        XCTAssertEqual(VideoFPS.allCases.map(\.framesPerSecond), [60, 50, 48, 30, 25, 24, 15, 10])
        XCTAssertEqual(GIFSize.allCases.map(\.maxWidth), [nil, 1200, 960, 800, 640, 500, 480, 320, 256, 200])
    }
}
