import AppKit
import KeyboardShortcuts

/// One line of the status menu. A feature is one entry, once it exists.
@MainActor
enum StatusMenuEntry {
    struct Item {
        let title: String
        let symbol: String
        var shortcut: KeyboardShortcuts.Name?
        var keyEquivalent: String = ""
        var isEnabled: ((AppActions) -> Bool)?
        /// For an item that is on or off: whether it has a checkmark.
        var isOn: ((AppActions) -> Bool)?
        /// For an item that stops what it started: what it is called and
        /// looks like meanwhile; nil the rest of the time.
        var meanwhile: ((AppActions) -> (title: String, symbol: String)?)?
        let run: (AppActions) -> Void
    }

    case item(Item)
    case submenu(title: String, symbol: String, [StatusMenuEntry])
    case separator

    var title: String? {
        switch self {
        case .item(let item): return item.title
        case .submenu(let title, _, _): return title
        case .separator: return nil
        }
    }

    var symbol: String? {
        switch self {
        case .item(let item): return item.symbol
        case .submenu(_, let symbol, _): return symbol
        case .separator: return nil
        }
    }
}

/// The status menu's contents, declared once. A plain `NSMenu` with
/// template SF Symbols, standard key equivalents and separators.
@MainActor
enum StatusMenuLayout {
    private typealias Item = StatusMenuEntry.Item

    static let entries: [StatusMenuEntry] = [
        .item(Item(title: "All-In-One", symbol: "rectangle.dashed", shortcut: .allInOne) { $0.allInOne() }),
        .item(Item(title: "Scrolling Capture", symbol: "arrow.up.and.down.text.horizontal", shortcut: .scrollingCapture) { $0.scrollingCapture() }),
        .item(Item(title: "Capture Area", symbol: "viewfinder", shortcut: .captureArea) { $0.captureArea() }),
        .item(Item(title: "Capture Previous Area", symbol: "arrow.clockwise", shortcut: .capturePreviousArea,
                   isEnabled: { $0.canCapturePreviousArea }) { $0.captureAreaPrevious() }),
        .item(Item(title: "Capture Fullscreen", symbol: "display", shortcut: .captureFullscreen) { $0.captureFullscreen() }),
        .item(Item(title: "Capture Window", symbol: "macwindow", shortcut: .captureWindow) { $0.captureWindow() }),
        .item(Item(title: "Self-Timer", symbol: "timer", shortcut: .selfTimer) { $0.captureWithTimer() }),
        .item(Item(title: "Capture Text", symbol: "text.viewfinder", shortcut: .captureText) { $0.captureText(lineBreaks: nil) }),
        .item(Item(title: "Record Screen", symbol: "record.circle", shortcut: .recordScreen,
                   meanwhile: { $0.isRecording ? ("Stop Recording", "stop.circle.fill") : nil }) { $0.recordScreen() }),
        .separator,
        .item(Item(title: "Open…", symbol: "pencil", shortcut: .annotateOpenFile) { $0.openImage() }),
        .item(Item(title: "Pin to the Screen…", symbol: "pin", shortcut: .pinImageFromFile) { $0.pinImageFromFile() }),
        .separator,
        .item(Item(title: "Hide Desktop Icons", symbol: "eye.slash", shortcut: .toggleDesktopIcons,
                   isOn: { $0.desktopIconsHidden }) { $0.toggleDesktopIcons() }),
        .item(Item(title: "Capture History…", symbol: "clock.arrow.circlepath", shortcut: .openCaptureHistory) { $0.showCaptureHistory() }),
        .submenu(title: "Overlays", symbol: "square.stack", [
            .item(Item(title: "Restore Recently Closed", symbol: "arrow.uturn.backward", shortcut: .restoreLastCapture) {
                $0.restoreRecentlyClosed()
            }),
            .item(Item(title: "Close All Overlays", symbol: "xmark.square", shortcut: .closeAllOverlays) { $0.closeAllOverlays() }),
            .item(Item(title: "Hide/Show Pinned", symbol: "eye.slash", shortcut: .togglePins) { $0.togglePinnedVisibility() }),
            .item(Item(title: "Unlock All Pinned", symbol: "lock.open") { $0.unlockAllPinned() }),
            .item(Item(title: "Close All Pinned", symbol: "pin.slash", shortcut: .closeAllPins) { $0.closeAllPinned() }),
        ]),
        .separator,
        .item(Item(title: "About Not Boring Screenshot…", symbol: "info.circle") { $0.showAbout() }),
        .item(Item(title: "Welcome Guide…", symbol: "sparkles") { $0.showWelcomeGuide() }),
        .item(Item(title: "Settings…", symbol: "gearshape", keyEquivalent: ",") { $0.showSettings() }),
        .item(Item(title: "Quit Not Boring Screenshot", symbol: "power", keyEquivalent: "q") { _ in NSApp.terminate(nil) }),
    ]

    static func buildMenu(actions: AppActions?) -> NSMenu {
        build(entries, actions: actions)
    }

    private static func build(_ entries: [StatusMenuEntry], actions: AppActions?) -> NSMenu {
        let menu = NSMenu()
        for entry in entries {
            switch entry {
            case .separator:
                menu.addItem(.separator())
            case .submenu(let title, let symbol, let children):
                let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
                item.image = image(symbol, title)
                item.submenu = build(children, actions: actions)
                menu.addItem(item)
            case .item(let spec):
                let target = StatusMenuTarget(spec: spec, actions: actions)
                let item = NSMenuItem(title: spec.title, action: #selector(StatusMenuTarget.run(_:)), keyEquivalent: spec.keyEquivalent)
                item.target = target
                item.representedObject = target      // keeps the target alive with the item
                item.image = image(spec.symbol, spec.title)
                if let shortcut = spec.shortcut {
                    item.setShortcut(for: shortcut)
                }
                menu.addItem(item)
            }
        }
        return menu
    }

    fileprivate static func image(_ symbol: String, _ label: String) -> NSImage? {
        let image = Icon.image(symbol, label, for: .menu)
        image?.accessibilityDescription = label
        return image
    }
}

/// Target of one menu item: runs its action and answers validation.
@MainActor
private final class StatusMenuTarget: NSObject, NSMenuItemValidation {
    let spec: StatusMenuEntry.Item
    weak var actions: AppActions?

    init(spec: StatusMenuEntry.Item, actions: AppActions?) {
        self.spec = spec
        self.actions = actions
    }

    @objc func run(_ sender: Any?) {
        guard let actions else { return }
        spec.run(actions)
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        guard let actions else { return false }
        if let meanwhile = spec.meanwhile {
            let now = meanwhile(actions) ?? (spec.title, spec.symbol)
            if menuItem.title != now.title {
                menuItem.title = now.title
                menuItem.image = StatusMenuLayout.image(now.symbol, now.title)
            }
        }
        if let isOn = spec.isOn { menuItem.state = isOn(actions) ? .on : .off }
        return spec.isEnabled?(actions) ?? true
    }
}
