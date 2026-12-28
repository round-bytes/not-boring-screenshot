import AppKit
import XCTest
@testable import NotBoringScreenshot

/// The settings window: ten tabs in a fixed order, all of them shown.
@MainActor
final class SettingsTabTests: XCTestCase {
    private var suiteName: String!
    private var settings: AppSettings!

    override func setUp() async throws {
        suiteName = "SettingsTabTests.\(UUID().uuidString)"
        settings = AppSettings(defaults: UserDefaults(suiteName: suiteName)!)
    }

    override func tearDown() async throws {
        UserDefaults().removePersistentDomain(forName: suiteName)
    }

    func testTabsAreInReferenceOrder() {
        XCTAssertEqual(SettingsTab.allCases.map(\.title),
                       ["General", "Wallpaper", "Shortcuts", "Quick Access", "Recording", "Screenshots", "Annotate",
                        "Cloud", "Advanced", "About"])
    }

    func testRecordingTabIsFifth() {
        XCTAssertEqual(SettingsTab.allCases.firstIndex(of: .recording), 4)
    }

    func testEveryTabGlyphResolves() {
        for tab in SettingsTab.allCases {
            XCTAssertNotNil(Icon.image(tab.glyph, tab.title, for: .tab), "missing glyph \(tab.glyph)")
        }
        XCTAssertEqual(Set(SettingsTab.allCases.map(\.glyph)).count, SettingsTab.allCases.count, "each tab has its own")
    }

    func testWindowHostsEveryTabWithUploadsOnOrOff() {
        for cloud in [false, true] {
            let env = AppEnvironment(settings: settings, permission: FakePermission(), isCloudAvailable: cloud, inputs: .fake())
            let controller = SettingsWindowController(environment: env)
            XCTAssertEqual(controller.tabIdentifiers, SettingsTab.allCases.map(\.rawValue))
            controller.close()
        }
    }

    func testShowSelectsByIdentifier() {
        let env = AppEnvironment(settings: settings, permission: FakePermission(), inputs: .fake())
        let controller = SettingsWindowController(environment: env)
        controller.show(tab: .screenshots)
        XCTAssertEqual(controller.selectedTabIdentifier, "screenshots")
        controller.show(tab: .cloud)
        XCTAssertEqual(controller.selectedTabIdentifier, "cloud")
        controller.show(tab: .recording)
        XCTAssertEqual(controller.selectedTabIdentifier, "recording")
        controller.show(tab: .about)
        XCTAssertEqual(controller.selectedTabIdentifier, "about")
        XCTAssertFalse(controller.window?.isVisible ?? true, "never on screen under test")
        controller.close()
    }

    // MARK: The Cloud tab is told when it is shown and left

    private var drive: FakeDriveAccount!
    private var secrets: CountingSecretStore!

    /// A window over a Cloud model on fakes, and the model.
    private func cloudWindow() -> (SettingsWindowController, CloudSettingsModel) {
        drive = FakeDriveAccount()
        secrets = CountingSecretStore()
        let model = CloudSettingsModel(drive: drive, cloud: FakeCloudServer(), settings: settings, secrets: secrets,
                                       bundle: Bundle(for: Self.self))
        model.announce = { _ in }
        let env = AppEnvironment(settings: settings, permission: FakePermission(), cloudSettings: model, inputs: .fake())
        return (SettingsWindowController(environment: env), model)
    }

    /// A Google sign-in that ends in the browser (connected, refused or timed
    /// out) brings the app forward with Settings in front, while Settings is
    /// open; one cancelled in the tab, or ending with Settings closed, does not.
    func testTheEndOfASignInBringsSettingsForward() async {
        let (controller, model) = cloudWindow()
        defer { controller.close() }
        var broughtForward = 0
        controller.bringForward = { broughtForward += 1 }
        settings.googleClientID = "abc.apps.googleusercontent.com"
        secrets.plant(GoogleCredentials.secretKey, "s0")
        controller.show(tab: .cloud)
        await model.refresh()
        XCTAssertEqual(model.driveStatus, .disconnected)

        drive.queue(.failure(.TimedOut))
        await model.connectDrive()
        XCTAssertEqual(broughtForward, 1, "timed out")
        drive.queue(.failure(.AccessDenied))
        await model.connectDrive()
        XCTAssertEqual(broughtForward, 2, "refused")

        // Cancelled in the tab: the person is there already.
        let waiting = expectation(description: "the sign-in waits")
        drive.onWaiting = { waiting.fulfill() }
        let connecting = Task { await model.connectDrive() }
        await fulfillment(of: [waiting], timeout: 5)
        model.cancelConnectDrive()
        await connecting.value
        XCTAssertEqual(model.driveStatus, .disconnected)
        XCTAssertEqual(broughtForward, 2, "cancelled in the tab")

        drive.queue(.success(Account(email: "a@example.com", displayName: "A")))
        await model.connectDrive()
        XCTAssertEqual(broughtForward, 3, "connected")

        // Settings closed meanwhile: nothing comes forward.
        await model.disconnectDrive()
        controller.close()
        drive.queue(.failure(.TimedOut))
        await model.connectDrive()
        XCTAssertEqual(broughtForward, 3, "Settings is closed")
    }

    func testClosingTheWindowForgetsWhatWasTyped() async {
        let (controller, model) = cloudWindow()
        controller.show(tab: .cloud)
        secrets.refusesWrites = true
        model.clientID = "abc.apps.googleusercontent.com"
        model.clientSecret = "s1"
        await model.saveCredentials()
        XCTAssertNotNil(model.credentialsMessage)
        model.token = "t1"
        controller.close()
        XCTAssertEqual(model.clientSecret, "")
        XCTAssertEqual(model.token, "")
        XCTAssertNil(model.credentialsMessage)
    }

    func testChoosingAnotherTabForgetsWhatWasTyped() {
        let (controller, model) = cloudWindow()
        controller.show(tab: .cloud)
        model.clientSecret = "s1"
        model.token = "t1"
        controller.select(.general)
        XCTAssertEqual(model.clientSecret, "")
        XCTAssertEqual(model.token, "")
        controller.close()
    }

    func testShowingTheCloudTabRefreshesEachTime() async {
        let (controller, _) = cloudWindow()
        let refreshed = expectation(description: "a refresh")
        refreshed.expectedFulfillmentCount = 2
        refreshed.assertForOverFulfill = true
        drive.onRefresh = { refreshed.fulfill() }
        controller.show(tab: .cloud)
        controller.close()
        controller.show(tab: .cloud)
        await fulfillment(of: [refreshed], timeout: 5)

        let chosen = expectation(description: "a refresh when the tab is chosen")
        drive.onRefresh = { chosen.fulfill() }
        controller.select(.general)
        controller.select(.cloud)
        await fulfillment(of: [chosen], timeout: 5)
        XCTAssertEqual(drive.refreshes, 3)
        controller.close()
    }
}
