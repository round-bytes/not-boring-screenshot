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
        // The test bundle, so that no client ID a build supplies is drawn.
        let settings = AppSettings(defaults: UserDefaults(suiteName: suiteName)!, bundle: Bundle(for: Self.self))
        let cloudSettings = CloudSettingsModel(drive: FakeDriveAccount(), cloud: FakeCloudServer(), settings: settings,
                                               secrets: CountingSecretStore(), bundle: Bundle(for: Self.self))
        let env = AppEnvironment(settings: settings, permission: FakePermission(), cloudSettings: cloudSettings, inputs: .fake())

        for tab in SettingsTab.allCases {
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

    /// The Cloud tab in every state of each destination, over fakes: one
    /// model per picture, set up the way a person would get there.
    func testRenderTheCloudPane() async throws {
        guard let dir = ProcessInfo.processInfo.environment["NBS_SNAPSHOT_DIR"] else {
            throw XCTSkip("NBS_SNAPSHOT_DIR is not set")
        }
        let suiteName = "SettingsSnapshotTests.\(UUID().uuidString)"
        defer { UserDefaults().removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: try XCTUnwrap(UserDefaults(suiteName: suiteName)), bundle: Bundle(for: Self.self))
        let clientID = "123456789012-example.apps.googleusercontent.com"

        let folder = try makeTempFolder("SettingsSnapshotTests-cloud")
        defer { try? FileManager.default.removeItem(at: folder) }

        /// A client secret is in the Keychain unless `secrets` says otherwise.
        func withSecret() -> CountingSecretStore {
            let secrets = CountingSecretStore()
            secrets.plant(GoogleCredentials.secretKey, "s0")
            return secrets
        }
        func model(_ destination: UploadDestinationKind, clientID: String = clientID, server: String = "https://cloud.example.com",
                   drive: FakeDriveAccount = FakeDriveAccount(), cloud: FakeCloudServer = FakeCloudServer(),
                   secrets: CountingSecretStore? = nil, bundle: Bundle = Bundle(for: Self.self)) -> CloudSettingsModel {
            let secrets = secrets ?? withSecret()
            settings.uploadDestination = destination
            settings.googleClientID = clientID
            settings.cloudServerURL = server
            let model = CloudSettingsModel(drive: drive, cloud: cloud, settings: settings, secrets: secrets, bundle: bundle)
            model.announce = { _ in }
            return model
        }
        /// `advanced` opens or closes Advanced as the person would; nil
        /// leaves it as the model has it.
        func draw(_ model: CloudSettingsModel, _ name: String, advanced: Bool? = false) throws {
            if let advanced { model.showsAdvanced = advanced }
            for (appearance, suffix) in [(NSAppearance.Name.aqua, "light"), (.darkAqua, "dark")] {
                try render(AnyView(CloudPane(model: model)), appearance: appearance,
                           to: URL(fileURLWithPath: dir).appendingPathComponent("cloud-\(name)-\(suffix).png"))
            }
        }
        func held(_ hold: FakeCallHold) -> XCTestExpectation {
            let reached = expectation(description: "held")
            hold.onHeld = { reached.fulfill() }
            return reached
        }
        /// Runs `work` in a task; the expectation is met when it returns, so
        /// a wait for it is bounded.
        func started(_ work: @escaping @MainActor () async -> Void) -> XCTestExpectation {
            let returned = expectation(description: "returned")
            Task {
                await work()
                returned.fulfill()
            }
            return returned
        }

        // Google Drive
        try draw(model(.googleDrive), "drive-checking")
        var drive = FakeDriveAccount()
        drive.configured = false
        var pane = model(.googleDrive, clientID: "", drive: drive)
        await pane.refresh()
        // A new install: Advanced open, and the guide beside the hint.
        try draw(pane, "drive-not-configured", advanced: nil)
        try draw(pane, "drive-not-configured-closed", advanced: false)

        pane = model(.googleDrive, secrets: CountingSecretStore())
        await pane.refresh()
        try draw(pane, "drive-no-secret", advanced: nil)
        try draw(pane, "drive-no-secret-closed", advanced: false)

        let built = try makeInfoBundle([GoogleCredentials.bundledSecretKey: "built-secret"], in: folder)
        pane = model(.googleDrive, secrets: CountingSecretStore(), bundle: built)
        await pane.refresh()
        try draw(pane, "drive-build-secret-advanced", advanced: true)

        pane = model(.googleDrive)
        await pane.refresh()
        try draw(pane, "drive-disconnected")
        try draw(pane, "drive-disconnected-advanced", advanced: true)
        pane.clientID = "098765432109-other.apps.googleusercontent.com"
        try draw(pane, "drive-disconnected-edited", advanced: true)

        drive = FakeDriveAccount()
        pane = model(.googleDrive, drive: drive)
        await pane.refresh()
        let waiting = expectation(description: "the sign-in waits")
        drive.onWaiting = { waiting.fulfill() }
        let connecting = started { [pane] in await pane.connectDrive() }
        await fulfillment(of: [waiting], timeout: 5)
        try draw(pane, "drive-connecting", advanced: true)
        pane.cancelConnectDrive()
        await fulfillment(of: [connecting], timeout: 5)

        drive = FakeDriveAccount()
        drive.ready = true
        pane = model(.googleDrive, drive: drive)
        await pane.refresh()
        try draw(pane, "drive-connected")
        try draw(pane, "drive-connected-advanced", advanced: true)
        let disconnect = FakeCallHold()
        drive.disconnectHold = disconnect
        let disconnectHeld = held(disconnect)
        let disconnecting = started { [pane] in await pane.disconnectDrive() }
        await fulfillment(of: [disconnectHeld], timeout: 5)
        try draw(pane, "drive-disconnecting")
        disconnect.release()
        await fulfillment(of: [disconnecting], timeout: 5)

        drive = FakeDriveAccount()
        drive.ready = true
        drive.failDisconnect(.Io("keychain"), forgets: false)
        pane = model(.googleDrive, drive: drive)
        await pane.refresh()
        await pane.disconnectDrive()
        try draw(pane, "drive-disconnect-failed")

        drive = FakeDriveAccount()
        drive.ready = true
        drive.goOffline()
        pane = model(.googleDrive, drive: drive)
        await pane.refresh()
        try draw(pane, "drive-connected-offline")

        drive = FakeDriveAccount()
        pane = model(.googleDrive, drive: drive)
        await pane.refresh()
        drive.queue(.failure(.TimedOut))
        await pane.connectDrive()
        try draw(pane, "drive-error")

        let refusing = withSecret()
        refusing.refusesWrites = true
        pane = model(.googleDrive, secrets: refusing)
        await pane.refresh()
        pane.clientSecret = "s1"
        await pane.saveCredentials()
        try draw(pane, "drive-secret-not-saved", advanced: true)

        // Not Boring Cloud
        try draw(model(.notBoringCloud), "server-checking")
        pane = model(.notBoringCloud, server: "")
        await pane.refresh()
        try draw(pane, "server-disconnected")
        pane.serverURL = "https://cloud.example.com"
        pane.token = "a-long-token"
        try draw(pane, "server-filled")

        var cloud = FakeCloudServer()
        let connect = FakeCallHold()
        cloud.connectHold = connect
        let connectHeld = held(connect)
        pane = model(.notBoringCloud, cloud: cloud)
        await pane.refresh()
        pane.token = "a-long-token"
        let joining = started { [pane] in await pane.connectCloud() }
        await fulfillment(of: [connectHeld], timeout: 5)
        try draw(pane, "server-connecting")
        connect.release()
        await fulfillment(of: [joining], timeout: 5)

        cloud = FakeCloudServer()
        cloud.ready = true
        pane = model(.notBoringCloud, cloud: cloud)
        await pane.refresh()
        try draw(pane, "server-connected")

        cloud = FakeCloudServer()
        pane = model(.notBoringCloud, cloud: cloud)
        await pane.refresh()
        pane.token = "a-wrong-token"
        cloud.queue(.failure(.AccessDenied))
        await pane.connectCloud()
        try draw(pane, "server-error")

        cloud = FakeCloudServer()
        cloud.ready = true
        cloud.failDisconnect(.Io("keychain"), forgets: false)
        pane = model(.notBoringCloud, cloud: cloud)
        await pane.refresh()
        await pane.disconnectCloud()
        try draw(pane, "server-disconnect-failed")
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
