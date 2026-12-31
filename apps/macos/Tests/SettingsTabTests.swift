import AppKit
import XCTest
@testable import Openshot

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

    /// The whole window with its tabs, photographed on the screen.
    func testRenderTheTabs() throws {
        guard let folder = ProcessInfo.processInfo.environment["NBS_SNAPSHOT_DIR"] else { throw XCTSkip("no folder for pictures") }
        let env = AppEnvironment(settings: settings, permission: FakePermission(), inputs: .fake())
        let controller = SettingsWindowController(environment: env)
        defer { controller.close() }
        controller.show(tab: .general)
        let window = try XCTUnwrap(controller.window)
        window.appearance = NSAppearance(named: .darkAqua)
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 1))
        let png = try XCTUnwrap(ScreenPhoto.photograph([window], in: window.frame).representation(using: .png, properties: [:]))
        try png.write(to: URL(fileURLWithPath: folder).appendingPathComponent("settings-tabs-dark.png"))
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
        let model = CloudSettingsModel(drive: drive, settings: settings, secrets: secrets,
                                       bundle: Bundle(for: Self.self))
        model.announce = { _ in }
        let env = AppEnvironment(settings: settings, permission: FakePermission(), cloudSettings: model, inputs: .fake())
        return (SettingsWindowController(environment: env), model)
    }

    /// A Google sign-in that ends in the browser, connected or refused,
    /// brings the app forward with Settings in front, while Settings is open.
    /// One that timed out does not: minutes after Connect, the person may be
    /// at work elsewhere. Nor does one cancelled in the tab, or one ending with
    /// Settings closed.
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
        XCTAssertEqual(model.driveStatus, .error(CloudSettingsModel.signInTimedOut))
        XCTAssertEqual(broughtForward, 0, "timed out")
        drive.queue(.failure(.AccessDenied))
        await model.connectDrive()
        XCTAssertEqual(broughtForward, 1, "refused")
        drive.queue(.failure(.ClientRejected))
        await model.connectDrive()
        XCTAssertEqual(broughtForward, 2, "the client refused")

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
        drive.queue(.failure(.AccessDenied))
        await model.connectDrive()
        XCTAssertEqual(broughtForward, 3, "Settings is closed")
    }

    /// Leaving the Cloud tab does not end a sign-in that waits. When it ends,
    /// Settings comes forward on the Cloud tab, which shows the outcome as the
    /// sign-in left it, not as a fresh look at the account would.
    func testASignInEndsOnTheCloudTab() async throws {
        let (controller, model) = cloudWindow()
        defer { controller.close() }
        controller.bringForward = {}
        settings.googleClientID = "abc.apps.googleusercontent.com"
        secrets.plant(GoogleCredentials.secretKey, "s0")
        controller.show(tab: .cloud)
        await model.refresh()

        controller.select(.general)
        drive.queue(.failure(.ClientRejected))
        await model.connectDrive()
        XCTAssertEqual(controller.selectedTabIdentifier, SettingsTab.cloud.rawValue)
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(model.driveStatus, .error(CloudSettingsModel.clientRejected), "the outcome stays in sight")

        controller.select(.general)
        drive.queue(.success(Account(email: "a@example.com", displayName: "A")))
        await model.connectDrive()
        XCTAssertEqual(controller.selectedTabIdentifier, SettingsTab.cloud.rawValue)

        // A time-out leaves Settings where it is.
        await model.disconnectDrive()
        controller.select(.general)
        drive.queue(.failure(.TimedOut))
        await model.connectDrive()
        XCTAssertEqual(controller.selectedTabIdentifier, SettingsTab.general.rawValue)
    }

    func testClosingTheWindowForgetsWhatWasTyped() async {
        let (controller, model) = cloudWindow()
        controller.show(tab: .cloud)
        secrets.refusesWrites = true
        model.clientID = "abc.apps.googleusercontent.com"
        model.clientSecret = "s1"
        await model.saveCredentials()
        XCTAssertNotNil(model.credentialsMessage)
        controller.close()
        XCTAssertEqual(model.clientSecret, "")
        XCTAssertNil(model.credentialsMessage)
    }

    func testChoosingAnotherTabForgetsWhatWasTyped() {
        let (controller, model) = cloudWindow()
        controller.show(tab: .cloud)
        model.clientSecret = "s1"
        controller.select(.general)
        XCTAssertEqual(model.clientSecret, "")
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
