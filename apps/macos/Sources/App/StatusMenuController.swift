import AppKit
import Combine
import KeyboardShortcuts

/// Puts the app's item in the menu bar and takes it away.
@MainActor
protocol StatusItemHosting: AnyObject {
    var isShown: Bool { get }
    func show(menu: NSMenu)
    func hide()
}

/// The real menu bar.
@MainActor
final class SystemStatusItemHost: StatusItemHosting {
    private var item: NSStatusItem?

    var isShown: Bool { item != nil }

    func show(menu: NSMenu) {
        guard item == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            // The pane with its curled corner, as a template image.
            let image = NSImage(named: "MenuBarIcon")
            image?.isTemplate = true
            image?.accessibilityDescription = "Not Boring Screenshot"
            button.image = image
        }
        item.menu = menu
        self.item = item
    }

    func hide() {
        guard let item else { return }
        NSStatusBar.system.removeStatusItem(item)
        self.item = nil
    }
}

/// Owns the menu bar item and its menu, and shows or hides the item as
/// Settings › General › Show icon says.
@MainActor
final class StatusMenuController: NSObject, NSMenuDelegate {
    private let host: StatusItemHosting
    private let menu: NSMenu
    private weak var actions: AppActions?
    private var observer: AnyCancellable?
    /// Told once each time the icon is turned off.
    private let iconWasHidden: () -> Void

    init(actions: AppActions, settings: AppSettings, host: StatusItemHosting? = nil,
         iconWasHidden: @escaping () -> Void = StatusMenuController.explainHiddenIcon) {
        self.host = host ?? SystemStatusItemHost()
        self.iconWasHidden = iconWasHidden
        self.actions = actions
        menu = StatusMenuLayout.buildMenu(actions: actions)
        super.init()
        menu.delegate = self
        if settings.showMenuBarIcon { self.host.show(menu: menu) }
        observer = settings.$showMenuBarIcon
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] shown in
                MainActor.assumeIsolated { self?.iconSettingChanged(shown) }
            }
    }

    private func iconSettingChanged(_ shown: Bool) {
        if shown {
            host.show(menu: menu)
        } else {
            host.hide()
            iconWasHidden()
        }
    }

    /// A standard alert saying the app keeps running and how to get back.
    static func explainHiddenIcon() {
        let alert = NSAlert()
        alert.messageText = "The menu bar icon is hidden"
        alert.informativeText = "Not Boring Screenshot keeps running and your shortcuts still work. To change settings, open the app again (from Finder, Spotlight or Launchpad): Settings appears."
        alert.addButton(withTitle: "OK")
        ScreenPresence.runModal(alert)
    }

    // While a menu is open the run loop is in tracking mode and hotkey events
    // would be buffered until it closes, so the shortcuts pause meanwhile.
    func menuWillOpen(_ menu: NSMenu) {
        KeyboardShortcuts.disable(KeyboardShortcuts.Name.allNames)
        actions?.setControlVariantsPaused(true, for: .statusMenu)
    }

    func menuDidClose(_ menu: NSMenu) {
        KeyboardShortcuts.enable(KeyboardShortcuts.Name.allNames)
        actions?.setControlVariantsPaused(false, for: .statusMenu)
    }
}
