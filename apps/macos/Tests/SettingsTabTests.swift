import AppKit
import XCTest
@testable import NotBoringScreenshot

/// The settings window: ten tabs in a fixed order, of which only the
/// ones with working settings are shown.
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

    func testCloudIsNotAvailableYet() {
        let off = SettingsTab.available(cloud: false)
        XCTAssertEqual(SettingsTab.available, off)
        XCTAssertEqual(off, [.general, .wallpaper, .shortcuts, .quickAccess, .recording, .screenshots, .annotate, .advanced, .about])
        XCTAssertEqual(SettingsTab.available(cloud: true), SettingsTab.allCases)
    }

    func testRecordingTabIsAvailable() {
        XCTAssertTrue(SettingsTab.recording.isAvailable)
        XCTAssertEqual(SettingsTab.available.firstIndex(of: .recording), 4)
    }

    func testEveryTabSymbolResolves() {
        for tab in SettingsTab.allCases {
            XCTAssertNotNil(Icon.image(tab.symbolName, tab.title, for: .tab), "missing SF Symbol \(tab.symbolName)")
        }
    }

    func testWindowHostsOnlyAvailableTabs() {
        for cloud in [false, true] {
            let env = AppEnvironment(settings: settings, permission: FakePermission(), isCloudAvailable: cloud, inputs: .fake())
            let controller = SettingsWindowController(environment: env)
            XCTAssertEqual(controller.tabIdentifiers, SettingsTab.available(cloud: cloud).map(\.rawValue))
            controller.close()
        }
    }

    func testShowSelectsByIdentifier() {
        let env = AppEnvironment(settings: settings, permission: FakePermission(), inputs: .fake())
        let controller = SettingsWindowController(environment: env)
        controller.show(tab: .screenshots)
        XCTAssertEqual(controller.selectedTabIdentifier, "screenshots")
        controller.show(tab: .cloud)
        XCTAssertEqual(controller.selectedTabIdentifier, "screenshots", "an unavailable tab leaves the selection alone")
        controller.show(tab: .recording)
        XCTAssertEqual(controller.selectedTabIdentifier, "recording")
        controller.show(tab: .about)
        XCTAssertEqual(controller.selectedTabIdentifier, "about")
        XCTAssertFalse(controller.window?.isVisible ?? true, "never on screen under test")
        controller.close()
    }
}
