import AppKit
import XCTest
@testable import NotBoringScreenshot

/// A menu bar the test controls: no real status item is ever created.
@MainActor
final class FakeStatusItemHost: StatusItemHosting {
    private(set) var isShown = false
    private(set) var showCount = 0
    var look = StatusItemLook.menu
    var onStop: (() -> Void)?
    func show(menu: NSMenu) { isShown = true; showCount += 1 }
    func hide() { isShown = false }
}

/// Settings › General: the menu bar icon and the way back in without it.
@MainActor
final class GeneralSettingsTests: XCTestCase {
    private var suiteName: String!
    private var settings: AppSettings!

    override func setUp() async throws {
        suiteName = "GeneralSettingsTests.\(UUID().uuidString)"
        settings = AppSettings(defaults: UserDefaults(suiteName: suiteName)!)
        settings.hasCompletedOnboarding = true
    }

    override func tearDown() async throws {
        UserDefaults().removePersistentDomain(forName: suiteName)
    }

    func testHidingTheIconRemovesTheStatusItem() {
        let host = FakeStatusItemHost()
        var explained = 0
        let controller = StatusMenuController(actions: FakeActions(isCloudAvailable: false), settings: settings,
                                              host: host, iconWasHidden: { explained += 1 })
        XCTAssertTrue(host.isShown)
        settings.showMenuBarIcon = false
        XCTAssertFalse(host.isShown, "removed at once")
        XCTAssertEqual(explained, 1, "one alert for the change")
        settings.showMenuBarIcon = true
        XCTAssertTrue(host.isShown)
        XCTAssertEqual(explained, 1)
        settings.showMenuBarIcon = false
        XCTAssertEqual(explained, 2, "once per change")
        withExtendedLifetime(controller) {}
    }

    func testAHiddenIconStaysHiddenAtLaunch() {
        settings.showMenuBarIcon = false
        let host = FakeStatusItemHost()
        let controller = StatusMenuController(actions: FakeActions(isCloudAvailable: false), settings: settings,
                                              host: host, iconWasHidden: { XCTFail("no alert at launch") })
        XCTAssertFalse(host.isShown)
        XCTAssertEqual(host.showCount, 0)
        withExtendedLifetime(controller) {}
    }

    func testReopenShowsSettingsWhenTheIconIsHidden() {
        let env = AppEnvironment(settings: settings, permission: FakePermission())
        env.handleReopen()
        XCTAssertFalse(env.settingsWindow.isOpen, "with the icon shown, reopening changes nothing")
        settings.showMenuBarIcon = false
        env.handleReopen()
        XCTAssertTrue(env.settingsWindow.isOpen, "the way back in")
        env.settingsWindow.close()
    }

    /// After capture's upload row, and its Recording column, are there only
    /// while uploads work.
    func testTheUploadRowHasARecordingColumnOnlyWithACloud() throws {
        XCTAssertFalse(AfterCaptureAction.rows(isCloudAvailable: false).contains(.upload))
        let row = try XCTUnwrap(AfterCaptureAction.rows(isCloudAvailable: true).first { $0 == .upload })
        XCTAssertEqual(row.title, "Upload to Cloud & copy link")
        XCTAssertEqual(row.setting, \AppSettings.uploadAfterCapture)
        XCTAssertEqual(row.recordingSetting, \AppSettings.uploadAfterRecording)
        // The table's two boxes write the two settings.
        settings[keyPath: try XCTUnwrap(row.recordingSetting)] = true
        XCTAssertTrue(settings.uploadAfterRecording)
        XCTAssertFalse(settings.uploadAfterCapture, "the Screenshot column is a setting of its own")
        let again = AppSettings(defaults: UserDefaults(suiteName: suiteName)!)
        XCTAssertTrue(again.uploadAfterRecording, "kept")
    }

    func testShutterSoundsAreTheSystemOnes() {
        XCTAssertTrue(FileManager.default.fileExists(atPath: SoundPlayer.screenCaptureSound.path),
                      "macOS's own screen-capture sound, referenced, not copied")
        for sound in ShutterSound.allCases {
            XCTAssertNotNil(SoundPlayer.sound(for: sound), "\(sound) resolves")
        }
        XCTAssertEqual(ShutterSound.standard.title, "Default")
    }
}
