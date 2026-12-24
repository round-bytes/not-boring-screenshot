import AppKit

/// The one way the app puts a window in front of the user, takes focus or
/// changes its activation policy. Under the test runner it does none of
/// these, so a test that opens a thumbnail, a pin, the editor or a window
/// never shows it on the screen of whoever runs the tests and never takes
/// focus from them. Everything else about the window (its frame, content,
/// first responder, delegate calls) still happens.
@MainActor
enum ScreenPresence {
    /// False under XCTest.
    static let isEnabled = !AppDelegate.isRunningTests

    /// Puts a window (usually a non-activating panel) on screen without
    /// activating the app.
    static func orderFront(_ window: NSWindow) {
        guard isEnabled else { return }
        window.orderFrontRegardless()
    }

    /// Shows a window controller's window, key and in front.
    static func show(_ controller: NSWindowController) {
        guard isEnabled else { return }
        controller.showWindow(nil)
        controller.window?.makeKeyAndOrderFront(nil)
    }

    /// Whether a click or a scroll at `point` would go to a window of ours.
    /// What lets them through does not count, nor what is behind another
    /// app's window.
    static func isOurs(at point: CGPoint) -> Bool {
        guard isEnabled else { return false }
        let window = NSApp.window(withWindowNumber: NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: 0))
        // One that was just taken away is still found for a moment.
        return window?.isVisible == true
    }

    /// Makes a window that is on screen the key window.
    static func makeKey(_ window: NSWindow) {
        guard isEnabled else { return }
        window.makeKey()
    }

    /// Brings the app to the front.
    static func activateApp() {
        guard isEnabled else { return }
        NSApp.activate()
    }

    /// Runs an alert; nil (and nothing shown) under the test runner.
    @discardableResult
    static func runModal(_ alert: NSAlert) -> NSApplication.ModalResponse? {
        guard isEnabled else { return nil }
        NSApp.activate()
        return alert.runModal()
    }

    /// Opens `menu` under `view`, as a pop-up button does. (Tracking a menu
    /// runs its own loop until it closes.)
    static func popUp(_ menu: NSMenu, below view: NSView) {
        guard isEnabled else { return }
        let origin = NSPoint(x: 0, y: view.isFlipped ? view.bounds.maxY + 4 : view.bounds.minY - 4)
        menu.popUp(positioning: nil, at: origin, in: view)
    }

    /// Shows `popover` hanging below `view`.
    static func show(_ popover: NSPopover, below view: NSView) {
        guard isEnabled else { return }
        popover.show(relativeTo: view.bounds, of: view, preferredEdge: .minY)
    }

    /// Shows the system's sharing services for the picker's items, above
    /// `view` (a button in the bottom bar).
    static func show(_ picker: NSSharingServicePicker, from view: NSView) {
        guard isEnabled else { return }
        picker.show(relativeTo: view.bounds, of: view, preferredEdge: .maxY)
    }

    /// Shows `sheet` on `window`; `completion` runs when it ends.
    static func beginSheet(_ sheet: NSWindow, for window: NSWindow, completion: ((NSApplication.ModalResponse) -> Void)? = nil) {
        guard isEnabled else { return }
        window.beginSheet(sheet, completionHandler: completion)
    }

    /// Shows `alert` as a sheet on `window`; `completion` runs when it ends.
    static func beginSheet(_ alert: NSAlert, for window: NSWindow, completion: @escaping (NSApplication.ModalResponse) -> Void) {
        guard isEnabled else { return }
        alert.beginSheetModal(for: window, completionHandler: completion)
    }

    /// Shows an open panel as a sheet on `window`.
    static func beginSheet(_ panel: NSOpenPanel, for window: NSWindow, completion: @escaping (NSApplication.ModalResponse) -> Void) {
        guard isEnabled else { return }
        panel.beginSheetModal(for: window, completionHandler: completion)
    }

    /// Brings up the system colour panel.
    static func showColorPanel() {
        guard isEnabled else { return }
        NSColorPanel.shared.makeKeyAndOrderFront(nil)
    }

    static func setActivationPolicy(_ policy: NSApplication.ActivationPolicy) {
        guard isEnabled else { return }
        NSApp.setActivationPolicy(policy)
    }
}
