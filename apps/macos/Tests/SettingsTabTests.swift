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

    func testRecordingAndCloudAreNotAvailableYet() {
        let off = SettingsTab.available(cloud: false)
        XCTAssertFalse(off.contains(.recording))
        XCTAssertFalse(off.contains(.cloud))
        XCTAssertEqual(SettingsTab.available, off)
        let on = SettingsTab.available(cloud: true)
        XCTAssertTrue(on.contains(.cloud))
        XCTAssertFalse(on.contains(.recording))
        XCTAssertEqual(on.count, off.count + 1)
        // Panes arrive with their tasks; Recording is the one still to come.
        XCTAssertEqual(off, [.general, .wallpaper, .shortcuts, .quickAccess, .screenshots, .annotate, .advanced, .about])
    }

    func testEveryTabSymbolResolves() {
        for tab in SettingsTab.allCases {
            XCTAssertNotNil(Icon.image(tab.symbolName, tab.title, for: .tab), "missing SF Symbol \(tab.symbolName)")
        }
    }

    func testWindowHostsOnlyAvailableTabs() {
        for cloud in [false, true] {
            let env = AppEnvironment(settings: settings, permission: FakePermission(), isCloudAvailable: cloud)
            let controller = SettingsWindowController(environment: env)
            XCTAssertEqual(controller.tabIdentifiers, SettingsTab.available(cloud: cloud).map(\.rawValue))
            controller.close()
        }
    }

    func testShowSelectsByIdentifier() {
        let env = AppEnvironment(settings: settings, permission: FakePermission())
        let controller = SettingsWindowController(environment: env)
        controller.show(tab: .screenshots)
        XCTAssertEqual(controller.selectedTabIdentifier, "screenshots")
        controller.show(tab: .recording)
        XCTAssertEqual(controller.selectedTabIdentifier, "screenshots", "an unavailable tab leaves the selection alone")
        controller.show(tab: .about)
        XCTAssertEqual(controller.selectedTabIdentifier, "about")
        XCTAssertFalse(controller.window?.isVisible ?? true, "never on screen under test")
        controller.close()
    }
}
