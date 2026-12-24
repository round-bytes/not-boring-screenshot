import AppKit
import SwiftUI
import XCTest
@testable import NotBoringScreenshot

/// Renders every settings pane to a PNG so its layout can be looked at
/// without launching the app. Skipped unless `NBS_SNAPSHOT_DIR` is set
/// (pass it to the test script as `TEST_RUNNER_NBS_SNAPSHOT_DIR`).
@MainActor
final class SettingsSnapshotTests: XCTestCase {
    func testRenderEveryPane() throws {
        guard let dir = ProcessInfo.processInfo.environment["NBS_SNAPSHOT_DIR"] else {
            throw XCTSkip("NBS_SNAPSHOT_DIR is not set")
        }
        let suiteName = "SettingsSnapshotTests.\(UUID().uuidString)"
        defer { UserDefaults().removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: UserDefaults(suiteName: suiteName)!)
        let env = AppEnvironment(settings: settings, permission: FakePermission(), inputs: .fake())

        for tab in SettingsTab.available(cloud: true) {
            let view = SettingsWindowController.view(for: tab, environment: env)
            try render(view, to: URL(fileURLWithPath: dir).appendingPathComponent("settings-\(tab.rawValue)-light.png"))
            guard [.general, .wallpaper, .screenshots, .advanced].contains(tab) else { continue }
            try render(SettingsWindowController.view(for: tab, environment: env), appearance: .darkAqua,
                       to: URL(fileURLWithPath: dir).appendingPathComponent("settings-\(tab.rawValue)-dark.png"))
        }
        // The parts of Recording, with something refused, and its sheets.
        let microphones = FakeMicrophones(), keys = FakeKeys()
        (microphones.status, keys.isGranted, keys.isUndecided) = (.denied, false, false)
        for (name, access) in [("", env.recordingAccess), ("-refused", RecordingAccess(.fake(microphones: microphones, keys: keys)))] {
            for segment in RecordingPane.Segment.allCases where name.isEmpty || segment != .gif {
                let switches = RecordingSwitches(settings: settings, access: access)
                if !name.isEmpty { switches.set(segment == .video ? .microphone : .inputMonitoring, true) }
                let pane = AnyView(RecordingPane(settings: settings, switches: switches, microphones: microphones, segment: segment))
                try renderBoth(pane, "settings-recording-\(segment)\(name)", in: dir)
            }
        }
        try renderBoth(AnyView(ClickOptionsSheet(settings: settings)), "sheet-clicks", in: dir)
        try renderBoth(AnyView(KeystrokeOptionsSheet(settings: settings)), "sheet-keystrokes", in: dir)
        // The whole shortcut list, which scrolls in the window.
        let fullList = ShortcutsPane(editorShortcuts: env.editorShortcuts, recordingShortcuts: env.recordingShortcuts,
                                     scrollingShortcuts: env.scrollingShortcuts, isCloudAvailable: true, listHeight: 1_900)
        try render(AnyView(fullList), to: URL(fileURLWithPath: dir).appendingPathComponent("settings-shortcuts-full-light.png"))
        try render(AnyView(fullList), appearance: .darkAqua, to: URL(fileURLWithPath: dir).appendingPathComponent("settings-shortcuts-full-dark.png"))
    }

    /// The editor's top bar with the Redaction tool chosen, so its style
    /// pill is filled in, and colour names on.
    func testRenderEditorToolbarControls() throws {
        guard let dir = ProcessInfo.processInfo.environment["NBS_SNAPSHOT_DIR"] else {
            throw XCTSkip("NBS_SNAPSHOT_DIR is not set")
        }
        let folder = try makeTempFolder("SettingsSnapshotTests")
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("base.png")
        try ImageFileWriter.writePNG(makeTestImage(width: 200, height: 100), scale: 1, to: file)
        let capture = Capture(id: UUID(), fileURL: file, pixelSize: CGSize(width: 200, height: 100), scale: 1, kind: .area,
                              screenRect: nil, displayID: CGMainDisplayID(), createdAt: Date(), savedURL: nil)
        let suiteName = "SettingsSnapshotTests.\(UUID().uuidString)"
        defer { UserDefaults().removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: UserDefaults(suiteName: suiteName)!)
        settings.showColorNames = true
        Glass.usesSystemMaterials = false
        defer { Glass.usesSystemMaterials = true }
        let controller = try EditorWindowController(capture: capture, registry: EditorRegistry(), host: nil, settings: settings)
        defer { controller.close() }
        controller.perform(.toolRedaction)
        let bar = controller.topBar
        bar.removeFromSuperview()
        bar.translatesAutoresizingMaskIntoConstraints = true
        bar.frame = NSRect(x: 0, y: 0, width: 1100, height: 52)
        bar.leadingInsetOverride = 91
        // An off-screen window of its own (never ordered front) to be drawn.
        let window = NSWindow(contentRect: bar.frame.offsetBy(dx: -10_000, dy: -10_000), styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .aqua)
        window.contentView = bar
        bar.layoutSubtreeIfNeeded()
        let rep = try XCTUnwrap(bar.bitmapImageRepForCachingDisplay(in: bar.bounds))
        bar.cacheDisplay(in: bar.bounds, to: rep)
        let data = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        try data.write(to: URL(fileURLWithPath: dir).appendingPathComponent("editor-topbar-redaction-light.png"))
        window.contentView = nil
    }

    private func renderBoth(_ view: AnyView, _ name: String, in dir: String) throws {
        for (appearance, suffix) in [(NSAppearance.Name.aqua, "light"), (.darkAqua, "dark")] {
            try render(view, appearance: appearance, to: URL(fileURLWithPath: dir).appendingPathComponent("\(name)-\(suffix).png"))
        }
    }

    private func render(_ view: AnyView, appearance: NSAppearance.Name = .aqua, to url: URL) throws {
        let host = NSHostingView(rootView: AnyView(view.background(Color(nsColor: .windowBackgroundColor))))
        host.appearance = NSAppearance(named: appearance)
        let size = host.fittingSize
        host.frame = NSRect(origin: .zero, size: size)
        // An off-screen window, never ordered front, gives the view a backing store.
        let window = NSWindow(contentRect: NSRect(x: -10_000, y: -10_000, width: size.width, height: size.height),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: appearance)
        window.backgroundColor = .windowBackgroundColor
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        let data = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        try data.write(to: url)
        window.contentView = nil
    }
}
