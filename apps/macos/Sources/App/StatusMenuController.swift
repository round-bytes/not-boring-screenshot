import AppKit
import Combine
import KeyboardShortcuts

/// Puts the app's item in the menu bar and takes it away.
@MainActor
protocol StatusItemHosting: AnyObject {
    var isShown: Bool { get }
    var look: StatusItemLook { get set }
    /// A click on it while something is being recorded.
    var onStop: (() -> Void)? { get set }
    func show(menu: NSMenu)
    func hide()
}

/// The real menu bar.
@MainActor
final class SystemStatusItemHost: NSObject, StatusItemHosting {
    private var item: NSStatusItem?
    private var menu: NSMenu?
    var onStop: (() -> Void)?
    var look = StatusItemLook.menu {
        didSet { if look != oldValue { dress() } }
    }

    var isShown: Bool { item != nil }

    func show(menu: NSMenu) {
        guard item == nil else { return }
        self.menu = menu
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        dress()
    }

    func hide() {
        guard let item else { return }
        NSStatusBar.system.removeStatusItem(item)
        self.item = nil
    }

    private func dress() {
        guard let item, let button = item.button else { return }
        look.dress(button)
        switch look {
        case .menu:
            item.length = NSStatusItem.squareLength
            item.menu = menu
        case .recording(let time):
            item.length = time == nil ? NSStatusItem.squareLength : NSStatusItem.variableLength
            // An item with a menu opens it on every click.
            item.menu = nil
            button.target = self
            button.action = #selector(clicked)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
    }

    /// While recording a click stops; with Control, or the right button, it
    /// opens the menu as usual.
    @objc private func clicked() {
        let event = NSApp.currentEvent
        guard event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true else { onStop?(); return }
        item?.menu = menu
        item?.button?.performClick(nil)
        dress()
    }
}

/// Owns the menu bar item and its menu, and shows or hides the item as
/// Settings › General › Show icon says. While something is being recorded it
/// is there in any case, to stop it.
@MainActor
final class StatusMenuController: NSObject, NSMenuDelegate {
    private let host: StatusItemHosting
    private let menu: NSMenu
    private weak var actions: AppActions?
    private var observers: Set<AnyCancellable> = []
    private var showsIcon: Bool
    /// Told once each time the icon is turned off.
    private let iconWasHidden: () -> Void

    init(actions: AppActions, settings: AppSettings, recorder: RecordingSession? = nil, host: StatusItemHosting? = nil,
         iconWasHidden: @escaping () -> Void = StatusMenuController.explainHiddenIcon) {
        self.host = host ?? SystemStatusItemHost()
        self.iconWasHidden = iconWasHidden
        self.actions = actions
        showsIcon = settings.showMenuBarIcon
        menu = StatusMenuLayout.buildMenu(actions: actions)
        super.init()
        menu.delegate = self
        placeItem()
        settings.$showMenuBarIcon
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] shown in
                MainActor.assumeIsolated { self?.iconSettingChanged(shown) }
            }
            .store(in: &observers)
        guard let recorder else { return }
        self.host.onStop = { [weak recorder] in Task { await recorder?.stop() } }
        recorder.$state.combineLatest(recorder.$elapsed, settings.$showRecordingTimeInMenuBar)
            .map { state, elapsed, showsTime -> StatusItemLook in
                state.isRunning ? .recording(time: showsTime ? RecordingTime.text(elapsed) : nil) : .menu
            }
            .removeDuplicates()
            .sink { [weak self] look in
                MainActor.assumeIsolated { self?.show(look) }
            }
            .store(in: &observers)
    }

    private func show(_ look: StatusItemLook) {
        host.look = look
        placeItem()
    }

    private func placeItem() {
        if showsIcon || host.look != .menu {
            if !host.isShown { host.show(menu: menu) }
        } else if host.isShown {
            host.hide()
        }
    }

    private func iconSettingChanged(_ shown: Bool) {
        showsIcon = shown
        placeItem()
        if !shown { iconWasHidden() }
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
