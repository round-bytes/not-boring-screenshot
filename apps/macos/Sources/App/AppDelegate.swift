import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var environment: AppEnvironment?
    private var statusMenu: StatusMenuController?
    /// Files opened before launching finished, as a double-click that starts
    /// the app does.
    private var filesToOpen: [URL] = []

    /// True when the process is hosting the unit-test bundle.
    static var isRunningTests: Bool { NSClassFromString("XCTestCase") != nil }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // The test bundle is hosted by the app; it must not start any UI.
        guard !Self.isRunningTests else { return }

        let settings = AppSettings()
        // The one place the real Keychain store and the upload services are
        // made; tests hand the environment their own. Making them reads no
        // Keychain item and builds no client: that waits for a first use.
        let secrets = KeychainSecretStore.forApp()
        let drive = DriveService(settings: settings, secrets: secrets)
        let cloud = CloudService(settings: settings, secrets: secrets)
        let destinations = UploadDestinations(googleDrive: drive, notBoringCloud: cloud)
        // Settings › Cloud connects these same two services.
        let cloudSettings = CloudSettingsModel(drive: drive, cloud: cloud, settings: settings, secrets: secrets)
        let environment = AppEnvironment(settings: settings, isCloudAvailable: true, uploadDestinations: destinations,
                                         cloudSettings: cloudSettings)
        self.environment = environment
        statusMenu = StatusMenuController(actions: environment, settings: environment.settings, recorder: environment.recorder)
        NSApp.mainMenu = MainMenu.build(actions: environment, shortcuts: environment.editorShortcuts)
        environment.start()
        environment.open(files: filesToOpen)
        filesToOpen = []
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        if let environment {
            environment.open(files: urls)
        } else {
            filesToOpen += urls
        }
    }

    /// A recording in progress is completed first.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        environment?.shouldTerminate { sender.reply(toApplicationShouldTerminate: true) } ?? .terminateNow
    }

    func applicationWillTerminate(_ notification: Notification) {
        environment?.finishBeforeQuitting()
    }

    /// Opening the app again while it runs: with the menu bar icon hidden,
    /// Settings is the way back in.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        environment?.handleReopen()
        return true
    }
}
