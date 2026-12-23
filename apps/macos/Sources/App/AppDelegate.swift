import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var environment: AppEnvironment?
    private var statusMenu: StatusMenuController?

    /// True when the process is hosting the unit-test bundle.
    static var isRunningTests: Bool { NSClassFromString("XCTestCase") != nil }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // The test bundle is hosted by the app; it must not start any UI.
        guard !Self.isRunningTests else { return }

        let environment = AppEnvironment()
        self.environment = environment
        statusMenu = StatusMenuController(actions: environment, settings: environment.settings, recorder: environment.recorder)
        NSApp.mainMenu = MainMenu.build(actions: environment, shortcuts: environment.editorShortcuts)
        environment.start()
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
