import AppKit
import XCTest
@testable import NotBoringScreenshot

/// Tests open thumbnails, pins, the editor and windows; none of them may
/// appear on the screen of whoever runs the tests or take focus.
@MainActor
final class ScreenPresenceTests: XCTestCase {
    private var tmp: URL!
    private var suiteName: String!
    private var env: AppEnvironment!

    override func setUp() async throws {
        tmp = try makeTempFolder("ScreenPresenceTests")
        suiteName = "ScreenPresenceTests.\(UUID().uuidString)"
        let settings = AppSettings(defaults: UserDefaults(suiteName: suiteName)!)
        settings.hasCompletedOnboarding = true
        let permission = FakePermission()
        permission.isGranted = true
        env = AppEnvironment(settings: settings, permission: permission)
    }

    override func tearDown() async throws {
        env.closeAllOverlays()
        env.closeAllPinned()
        env = nil
        UserDefaults().removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: tmp)
    }

    private func capture() throws -> Capture {
        let file = tmp.appendingPathComponent("\(UUID().uuidString).png")
        try ImageFileWriter.writePNG(makeTestImage(width: 60, height: 40), scale: 1, to: file)
        return Capture(id: UUID(), fileURL: file, pixelSize: CGSize(width: 60, height: 40), scale: 1, kind: .area,
                       screenRect: nil, displayID: CGMainDisplayID(), createdAt: Date(), savedURL: nil)
    }

    private var visibleWindows: [NSWindow] { NSApp.windows.filter(\.isVisible) }

    func testTheGateIsClosedUnderTests() {
        XCTAssertFalse(ScreenPresence.isEnabled)
    }

    func testNothingTheTestsOpenReachesTheScreen() throws {
        let policy = NSApp.activationPolicy()
        let thumbnail = try capture()
        let pinned = try capture()
        let edited = try capture()

        env.present(thumbnail)
        XCTAssertNotNil(env.quickAccess.panels[thumbnail.id], "the thumbnail exists")
        env.pin(pinned)
        XCTAssertEqual(env.pins.panels.count, 1, "the pin exists")
        env.annotate(edited)
        let editor = try XCTUnwrap(env.openEditor(for: edited.id), "the editor exists")
        env.showSettings()
        env.showWelcomeGuide()

        XCTAssertEqual(visibleWindows.map(\.title), [], "no window or panel is on screen")
        XCTAssertEqual(NSApp.activationPolicy(), policy, "no Dock icon was added")

        editor.close()
        XCTAssertEqual(NSApp.activationPolicy(), policy)
        for window in NSApp.windows where window is NSPanel == false { window.close() }
    }
}
