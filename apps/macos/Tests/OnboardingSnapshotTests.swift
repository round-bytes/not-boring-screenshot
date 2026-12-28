import AppKit
import SwiftUI
import XCTest
@testable import NotBoringScreenshot

/// Renders every step of the welcome guide to a PNG so its layout can be
/// looked at without launching the app. Skipped unless `NBS_SNAPSHOT_DIR`
/// is set (pass it to xcodebuild as `TEST_RUNNER_NBS_SNAPSHOT_DIR`).
@MainActor
final class OnboardingSnapshotTests: XCTestCase {
    func testRenderEveryStep() throws {
        guard let dir = ProcessInfo.processInfo.environment["NBS_SNAPSHOT_DIR"] else {
            throw XCTSkip("NBS_SNAPSHOT_DIR is not set")
        }
        let suiteName = "OnboardingSnapshotTests.\(UUID().uuidString)"
        defer { UserDefaults().removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: UserDefaults(suiteName: suiteName)!)
        let permission = FakePermission()
        permission.isGranted = true
        let system = FakeSystemShortcuts()
        let model = OnboardingModel(permission: permission, settings: settings, shortcuts: FakeShortcutStore(),
                                    systemShortcuts: system)
        let actions = OnboardingActions(relaunch: {}, openKeyboardSettings: {}, setUpCloud: { _ in }, learnAboutCloud: {},
                                        close: {})

        var shots: [(String, () -> Void)] = OnboardingStep.allCases.map { step in
            (step.rawValue, { model.start(at: step) })
        }
        shots.append(("systemKeys-done", {
            model.start(at: .systemKeys)
            model.choose(.replaceSystem)
            system.state = SystemShortcutState(fullscreenFree: true, areaFree: true)
            model.refresh()
        }))
        // Last: it takes the permission away.
        shots.append(("permission-needed", {
            permission.isGranted = false
            model.start(at: .permission)
            model.refresh()
        }))

        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            permission.isGranted = true
            system.state = SystemShortcutState(fullscreenFree: false, areaFree: false)
            for (name, prepare) in shots {
                prepare()
                let host = NSHostingView(rootView: OnboardingView(model: model, actions: actions)
                    .background(Color(nsColor: .windowBackgroundColor)))
                host.appearance = NSAppearance(named: appearance)
                let size = host.fittingSize
                host.frame = NSRect(origin: .zero, size: size)
                // An off-screen window gives the view a backing store and its materials.
                let window = NSWindow(contentRect: NSRect(x: -10_000, y: -10_000, width: size.width, height: size.height),
                                      styleMask: [.borderless], backing: .buffered, defer: false)
                window.appearance = NSAppearance(named: appearance)
                window.contentView = host
                host.layoutSubtreeIfNeeded()
                let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: rep)
                let data = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
                let suffix = appearance == .aqua ? "light" : "dark"
                try data.write(to: URL(fileURLWithPath: dir).appendingPathComponent("guide-\(name)-\(suffix).png"))
                window.contentView = nil
            }
        }
    }
}
