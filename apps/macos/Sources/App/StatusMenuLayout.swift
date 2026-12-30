import AppKit
import KeyboardShortcuts

/// One line of the status menu. A feature is one entry, once it exists.
@MainActor
enum StatusMenuEntry {
    struct Item {
        let title: String
        /// nil for the app's own lines, which have no glyph, and for a
        /// glyph the app draws.
        let symbol: String?
        /// A glyph the app draws, or a symbol it changes.
        var role: Icon.Role?
        var shortcut: KeyboardShortcuts.Name?
        var keyEquivalent: String = ""
        var isEnabled: ((AppActions) -> Bool)?
        /// For an item that is only there some of the time: whether it is now.
        var isShown: ((AppActions) -> Bool)?
        /// For an item that is on or off: whether it has a checkmark.
        var isOn: ((AppActions) -> Bool)?
        /// For an item that stops what it started: what it is called and
        /// looks like meanwhile; nil the rest of the time.
        var meanwhile: ((AppActions) -> (title: String, symbol: String?)?)?
        let run: (AppActions) -> Void
    }

    case item(Item)
    case submenu(title: String, symbol: String, [StatusMenuEntry])
    /// The last uploads; not there while there are none.
    case recentUploads
    case separator

    var title: String? {
        switch self {
        case .item(let item): return item.title
        case .submenu(let title, _, _): return title
        case .recentUploads: return String(localized: .menuRecentUploads)
        case .separator: return nil
        }
    }

    var symbol: String? {
        switch self {
        case .item(let item): return item.symbol
        case .submenu(_, let symbol, _): return symbol
        case .recentUploads: return "arrow.up.circle"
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
        .item(Item(title: String(localized: .menuAllInOne), symbol: "1.circle", shortcut: .allInOne) { $0.allInOne() }),
        .item(Item(title: String(localized: .menuCaptureArea), symbol: "viewfinder", shortcut: .captureArea) { $0.captureArea() }),
        .item(Item(title: String(localized: .menuCapturePreviousArea), symbol: nil, role: .previousArea, shortcut: .capturePreviousArea,
                   isEnabled: { $0.canCapturePreviousArea }) { $0.captureAreaPrevious() }),
        .item(Item(title: String(localized: .menuCaptureFullscreen), symbol: nil, role: .modeFullscreen, shortcut: .captureFullscreen) { $0.captureFullscreen() }),
        .item(Item(title: String(localized: .menuCaptureWindow), symbol: "macwindow", shortcut: .captureWindow) { $0.captureWindow() }),
        .item(Item(title: String(localized: .menuScrollingCapture), symbol: nil, role: .modeScrolling, shortcut: .scrollingCapture) { $0.scrollingCapture() }),
        .item(Item(title: String(localized: .menuSelfTimer), symbol: "timer", shortcut: .selfTimer) { $0.captureWithTimer() }),
        .item(Item(title: String(localized: .menuCaptureText), symbol: nil, role: .modeText, shortcut: .captureText) { $0.captureText(lineBreaks: nil) }),
        .item(Item(title: String(localized: .menuRecordScreen), symbol: nil, role: .camera, shortcut: .recordScreen,
                   meanwhile: { $0.isRecording ? (String(localized: .menuStopRecording), "stop.circle.fill") : nil }) { $0.recordScreen() }),
        .separator,
        .item(Item(title: String(localized: .menuHideDesktopIcons), symbol: "eye.slash", shortcut: .toggleDesktopIcons,
                   isOn: { $0.desktopIconsHidden }) { $0.toggleDesktopIcons() }),
        .separator,
        .item(Item(title: String(localized: .menuOpen), symbol: nil, role: .openFile, shortcut: .annotateOpenFile) { $0.openImage() }),
        .item(Item(title: String(localized: .menuOpenFromClipboard), symbol: "doc.on.clipboard", keyEquivalent: "v",
                   isShown: { $0.canOpenFromClipboard }) { $0.annotateFromClipboard() }),
        .item(Item(title: String(localized: .menuPinImage), symbol: nil, role: .pinFile, shortcut: .pinImageFromFile) { $0.pinImageFromFile() }),
        .separator,
        .item(Item(title: String(localized: .menuCaptureHistory), symbol: "clock.arrow.circlepath", shortcut: .openCaptureHistory) { $0.showCaptureHistory() }),
        .recentUploads,
        .separator,
        .submenu(title: String(localized: .menuOverlays), symbol: "square.stack", [
            .item(Item(title: String(localized: .menuRestoreRecentlyClosed), symbol: "arrow.uturn.backward", shortcut: .restoreLastCapture) {
                $0.restoreRecentlyClosed()
            }),
            .item(Item(title: String(localized: .menuCloseAllOverlays), symbol: "xmark.square", shortcut: .closeAllOverlays) { $0.closeAllOverlays() }),
            .item(Item(title: String(localized: .menuTogglePinned), symbol: "eye.slash", shortcut: .togglePins) { $0.togglePinnedVisibility() }),
            .item(Item(title: String(localized: .menuUnlockAllPinned), symbol: "lock.open") { $0.unlockAllPinned() }),
            .item(Item(title: String(localized: .menuCloseAllPinned), symbol: "pin.slash", shortcut: .closeAllPins) { $0.closeAllPinned() }),
        ]),
        .separator,
        .item(Item(title: String(localized: .menuAbout), symbol: nil) { $0.showAbout() }),
        .item(Item(title: String(localized: .menuWelcomeGuide), symbol: nil) { $0.showWelcomeGuide() }),
        .separator,
        .item(Item(title: String(localized: .menuSettings), symbol: nil, keyEquivalent: ",") { $0.showSettings() }),
        .separator,
        .item(Item(title: String(localized: .menuQuit), symbol: nil, keyEquivalent: "q") { _ in NSApp.terminate(nil) }),
    ]

    static func buildMenu(actions: AppActions?) -> NSMenu {
        let menu = build(entries, actions: actions)
        update(menu)
        return menu
    }

    /// Shows and hides the items that are only there some of the time; asked
    /// for each time the menu opens.
    static func update(_ menu: NSMenu) {
        for item in menu.items {
            if let list = item.submenu as? RecentUploadsMenu {
                list.fill()
                item.isHidden = list.items.isEmpty
                continue
            }
            guard let target = item.representedObject as? StatusMenuTarget, let isShown = target.spec.isShown else { continue }
            item.isHidden = !(target.actions.map(isShown) ?? false)
        }
    }

    private static func build(_ entries: [StatusMenuEntry], actions: AppActions?) -> NSMenu {
        let menu = NSMenu()
        for entry in entries {
            switch entry {
            case .separator:
                menu.addItem(.separator())
            case .submenu(let title, let symbol, let children):
                let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
                setImage(of: item, symbol, nil, title)
                item.submenu = build(children, actions: actions)
                menu.addItem(item)
            case .recentUploads:
                let title = entry.title ?? ""
                let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
                setImage(of: item, entry.symbol, nil, title)
                item.submenu = RecentUploadsMenu(actions: actions)
                item.isHidden = true
                menu.addItem(item)
            case .item(let spec):
                let target = StatusMenuTarget(spec: spec, actions: actions)
                let item = NSMenuItem(title: spec.title, action: #selector(StatusMenuTarget.run(_:)), keyEquivalent: spec.keyEquivalent)
                item.target = target
                item.representedObject = target      // keeps the target alive with the item
                setImage(of: item, spec.symbol, spec.role, spec.title)
                if let shortcut = spec.shortcut {
                    item.setShortcut(for: shortcut)
                }
                menu.addItem(item)
            }
        }
        return menu
    }

    fileprivate static func setImage(of item: NSMenuItem, _ symbol: String?, _ role: Icon.Role?, _ label: String) {
        let glyph = symbol.flatMap { Icon.image($0, label, for: .statusMenu) } ?? role.flatMap { Icon.image($0, label, for: .statusMenu) }
        item.image = glyph.map { Icon.centred($0, side: ChromeDrawing.statusMenuIconSide) }
        item.image?.accessibilityDescription = label
        // macOS 27 leaves menu images out unless an item asks for its own.
        #if compiler(>=6.4)
        if #available(macOS 27.0, *) { item.preferredImageVisibility = .visible }
        #endif
    }
}

/// The last uploads: a click copies the link, and with Option opens it.
@MainActor
private final class RecentUploadsMenu: NSMenu {
    private weak var actions: AppActions?

    init(actions: AppActions?) {
        self.actions = actions
        super.init(title: "")
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func fill() {
        removeAllItems()
        guard let uploads = actions?.recentUploads, !uploads.isEmpty else { return }
        for upload in uploads {
            add(upload.name, String(localized: .menuCopyLinkTip)) { $0.copyLink(of: upload) }
            let open = add(String(localized: .menuOpenLink(name: upload.name))) { $0.openLink(of: upload) }
            open.isAlternate = true
            open.keyEquivalentModifierMask = .option
        }
        addItem(.separator())
        add(String(localized: .menuClearUploads)) { $0.clearRecentUploads() }
    }

    @discardableResult
    private func add(_ title: String, _ tip: String? = nil, _ run: @escaping (AppActions) -> Void) -> NSMenuItem {
        let target = StatusMenuTarget(spec: .init(title: title, symbol: nil, run: run), actions: actions)
        let item = NSMenuItem(title: title, action: #selector(StatusMenuTarget.run(_:)), keyEquivalent: "")
        item.target = target
        item.representedObject = target
        item.toolTip = tip
        addItem(item)
        return item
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
                StatusMenuLayout.setImage(of: menuItem, now.symbol, now.symbol == nil ? spec.role : nil, now.title)
            }
        }
        if let isOn = spec.isOn { menuItem.state = isOn(actions) ? .on : .off }
        return spec.isEnabled?(actions) ?? true
    }
}
