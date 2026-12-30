import AppKit
import XCTest
@testable import NotBoringScreenshot

/// The recording choices added for parity: looks of clicks and keys, camera
/// shapes, notifications left out, and the microphone meter.
@MainActor
final class RecordingOptionTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!

    override func setUp() async throws {
        suiteName = "RecordingOptionTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() async throws { UserDefaults().removePersistentDomain(forName: suiteName) }

    func testNewChoicesAreKept() {
        let settings = AppSettings(defaults: defaults)
        XCTAssertEqual(settings.cameraShape, .circle)
        XCTAssertFalse(settings.hideNotificationsInRecordings)
        settings.clickStyle = ClickStyle(isFilled: true, isAnimated: false)
        settings.keystrokeStyle = KeystrokeStyle(size: .large, theme: .light)
        settings.cameraShape = .wide
        settings.hideNotificationsInRecordings = true
        let again = AppSettings(defaults: defaults)
        XCTAssertEqual(again.clickStyle, settings.clickStyle)
        XCTAssertEqual(again.keystrokeStyle, settings.keystrokeStyle)
        XCTAssertEqual(again.cameraShape, .wide)
        XCTAssertTrue(again.hideNotificationsInRecordings)
    }

    func testAFilledRingHasNoOutline() throws {
        let ring = try XCTUnwrap(ClickRingsPanel.ring(ClickStyle(isFilled: true), scale: 2) as? CAShapeLayer)
        XCTAssertEqual(ring.lineWidth, 0)
        XCTAssertEqual(try XCTUnwrap(ring.fillColor).alpha, 0.65, accuracy: 0.01)
    }

    func testKeysGrowWithTheirSizeAndTakeTheirTheme() throws {
        let area = CGRect(x: 0, y: 0, width: 800, height: 600)
        func panel(_ style: KeystrokeStyle) -> KeystrokesPanel {
            let panel = KeystrokesPanel(area: area, style: style, after: { _, _ in })
            panel.pressed(KeyPress(keyCode: 36, characters: "\r", modifiers: .command))
            return panel
        }
        let small = panel(KeystrokeStyle(size: .small, theme: .light)), large = panel(KeystrokeStyle(size: .large, theme: .dark))
        XCTAssertLessThan(small.frame.height, large.frame.height)
        XCTAssertEqual(small.appearance?.name, .aqua)
        XCTAssertEqual(KeystrokeSize.allCases.map(\.scale), KeystrokeSize.allCases.map(\.scale).sorted())
        XCTAssertEqual(KeystrokeSize(rawValue: "medium")?.scale, 1, "what an earlier version stored")
        XCTAssertEqual(large.appearance?.name, .darkAqua)
    }

    func testCameraShapes() {
        let area = CGRect(x: 100, y: 100, width: 800, height: 600)
        let wide = CameraPlacement.start(.medium, shape: .wide, in: area)
        XCTAssertEqual(wide.size, CGSize(width: 320, height: 180))
        XCTAssertTrue(area.contains(wide))
        XCTAssertEqual(CameraShape.circle.cornerRadius(of: CGSize(width: 180, height: 180)), 90)
        XCTAssertEqual(CameraShape.square.cornerRadius(of: CGSize(width: 180, height: 180)), 18)
        let narrow = CameraPlacement.start(.large, shape: .wide, in: CGRect(x: 0, y: 0, width: 200, height: 600))
        XCTAssertLessThanOrEqual(narrow.width, 200)
    }

    func testNotificationCenterIsLeftOutButItsWidgetsStay() {
        let windows = [ListedWindow(id: 1, owner: "com.apple.notificationcenterui", layer: -20),
                       ListedWindow(id: 2, owner: "com.apple.notificationcenterui", layer: 21),
                       ListedWindow(id: 3, owner: "com.example.app", layer: 0)]
        let shown = CaptureExclusions(recording: windows, ownApp: "own", keptOwn: [], hidesDesktopIcons: false, hidesNotifications: true)
        XCTAssertEqual(shown.remaining(of: windows).map(\.id), [1, 3])
        let bare = CaptureExclusions(recording: windows, ownApp: "own", keptOwn: [], hidesDesktopIcons: true, hidesNotifications: true)
        XCTAssertEqual(bare.remaining(of: windows).map(\.id), [3])
        let usual = CaptureExclusions(recording: windows, ownApp: "own", keptOwn: [], hidesDesktopIcons: false)
        XCTAssertEqual(usual.remaining(of: windows).map(\.id), [1, 2, 3])
    }

    func testTheMeterReadsTenTimesASecondAndTellsOfSilenceOnce() {
        let silent = MicrophoneMeter()
        var told = 0, readings = 0
        for _ in 0..<500 {
            guard let reading = silent.take(peak: 0, duration: 0.01) else { continue }
            readings += 1
            XCTAssertEqual(reading.level, 0)
            if reading.isSilentFromTheStart { told += 1 }
        }
        XCTAssertEqual(readings, 50)
        XCTAssertEqual(told, 1)
        let speaking = MicrophoneMeter()
        XCTAssertEqual(speaking.take(peak: 1, duration: 0.1)?.level, 1)
        for _ in 0..<100 { XCTAssertNotEqual(speaking.take(peak: 0, duration: 0.1)?.isSilentFromTheStart, true) }
    }

    func testTheControlsGrowAMeter() {
        let panel = RecordingControlsPanel()
        let width = panel.size.width
        panel.showMicrophone(level: 0.5)
        XCTAssertGreaterThan(panel.size.width, width)
        XCTAssertEqual(panel.meter?.level, 0.5)
    }
}
