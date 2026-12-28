import AppKit
import Combine

/// The main menu, shown while a regular window (the editor, settings) makes
/// the app active. Editing and zoom items go down the responder chain, so
/// the focused editor or text field answers them.
@MainActor
enum MainMenu {
    static let appName = "Not Boring Screenshot"

    /// Editor items take their key equivalents from `shortcuts` and follow
    /// every change to it.
    static func build(actions: AppActions, shortcuts: LocalShortcutStore? = nil) -> NSMenu {
        let store = shortcuts ?? LocalShortcutStore(isCloudAvailable: actions.isCloudAvailable)
        let binder = EditorMenuShortcuts(store: store)
        let main = NSMenu()
        let app = submenu(appName, appMenu(actions))
        app.representedObject = binder                     // keeps the binder alive with the menu
        main.addItem(app)
        main.addItem(submenu(String(localized: .mainMenuFile), fileMenu(actions, binder)))
        main.addItem(submenu(String(localized: .mainMenuEdit), editMenu(binder)))
        main.addItem(submenu(String(localized: .mainMenuView), viewMenu()))
        let window = windowMenu()
        main.addItem(submenu(String(localized: .mainMenuWindow), window))
        NSApp.windowsMenu = window
        return main
    }

    private static func submenu(_ title: String, _ menu: NSMenu) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        menu.title = title
        item.submenu = menu
        return item
    }

    private static func item(_ title: String, _ action: Selector?, _ key: String = "",
                             _ modifiers: NSEvent.ModifierFlags = [.command]) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = modifiers
        return item
    }

    private static func run(_ title: String, _ key: String = "", _ modifiers: NSEvent.ModifierFlags = [.command],
                            _ body: @escaping @MainActor () -> Void) -> NSMenuItem {
        let target = MenuClosureTarget(body)
        let item = item(title, #selector(MenuClosureTarget.run(_:)), key, modifiers)
        item.target = target
        item.representedObject = target   // keeps the target alive with the item
        return item
    }

    private static func appMenu(_ actions: AppActions) -> NSMenu {
        let menu = NSMenu()
        menu.addItem(run(String(localized: .mainMenuAbout(name: appName))) { [weak actions] in actions?.showAbout() })
        menu.addItem(.separator())
        menu.addItem(run(String(localized: .menuSettings), ",") { [weak actions] in actions?.showSettings() })
        menu.addItem(.separator())
        menu.addItem(item(String(localized: .mainMenuHide(name: appName)), #selector(NSApplication.hide(_:)), "h"))
        menu.addItem(item(String(localized: .mainMenuHideOthers), #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]))
        menu.addItem(item(String(localized: .mainMenuShowAll), #selector(NSApplication.unhideAllApplications(_:))))
        menu.addItem(.separator())
        menu.addItem(item(String(localized: .mainMenuQuit), #selector(NSApplication.terminate(_:)), "q"))
        return menu
    }

    private static func fileMenu(_ actions: AppActions, _ binder: EditorMenuShortcuts) -> NSMenu {
        let menu = NSMenu()
        menu.addItem(run(String(localized: .menuOpen), "o") { [weak actions] in actions?.openImage() })
        menu.addItem(.separator())
        menu.addItem(item(String(localized: .commonClose), #selector(NSWindow.performClose(_:)), "w"))
        menu.addItem(binder.bind(item(String(localized: .commonSave), #selector(EditorMenuActions.saveCapture(_:))), to: .save))
        menu.addItem(binder.bind(item(String(localized: .commonSaveAs), #selector(EditorMenuActions.saveCaptureAs(_:))), to: .saveAs))
        menu.addItem(.separator())
        if actions.isCloudAvailable {
            menu.addItem(binder.bind(item(String(localized: .commonUpload), #selector(EditorMenuActions.uploadCapture(_:))), to: .upload))
        }
        menu.addItem(binder.bind(item(String(localized: .commonPinToScreen), #selector(EditorMenuActions.pinCapture(_:))), to: .pin))
        menu.addItem(.separator())
        menu.addItem(binder.bind(item(String(localized: .commonPrint), #selector(EditorMenuActions.printCapture(_:))), to: .print))
        return menu
    }

    private static func editMenu(_ binder: EditorMenuShortcuts) -> NSMenu {
        let menu = NSMenu()
        menu.addItem(item(String(localized: .mainMenuUndo), #selector(EditorMenuActions.undo(_:)), "z"))
        menu.addItem(item(String(localized: .mainMenuRedo), #selector(EditorMenuActions.redo(_:)), "z", [.command, .shift]))
        menu.addItem(.separator())
        menu.addItem(item(String(localized: .mainMenuCut), #selector(NSText.cut(_:)), "x"))
        menu.addItem(item(String(localized: .commonCopy), #selector(NSText.copy(_:)), "c"))
        menu.addItem(binder.bind(item(String(localized: .mainMenuCopyScreenshot), #selector(EditorMenuActions.copyCapture(_:))), to: .copyScreenshot))
        menu.addItem(item(String(localized: .mainMenuPaste), #selector(NSText.paste(_:)), "v"))
        menu.addItem(item(String(localized: .commonDelete), #selector(EditorMenuActions.delete(_:))))
        menu.addItem(item(String(localized: .mainMenuSelectAll), #selector(NSText.selectAll(_:)), "a"))
        menu.addItem(.separator())
        menu.addItem(binder.bind(item(String(localized: .mainMenuDuplicate), #selector(EditorMenuActions.duplicate(_:))), to: .duplicateObject))
        return menu
    }

    private static func viewMenu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(item(String(localized: .mainMenuZoomIn), #selector(EditorMenuActions.zoomIn(_:)), "+"))
        // ⌘= also zooms in, as in other Mac apps, without a second visible item.
        let alternate = item(String(localized: .mainMenuZoomIn), #selector(EditorMenuActions.zoomIn(_:)), "=")
        alternate.isHidden = true
        alternate.allowsKeyEquivalentWhenHidden = true
        menu.addItem(alternate)
        menu.addItem(item(String(localized: .mainMenuZoomOut), #selector(EditorMenuActions.zoomOut(_:)), "-"))
        menu.addItem(item(String(localized: .mainMenuZoomToFit), #selector(EditorMenuActions.zoomToFit(_:)), "0"))
        menu.addItem(item(String(localized: .mainMenuActualSize), #selector(EditorMenuActions.zoomToActualSize(_:)), "1"))
        return menu
    }

    private static func windowMenu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(item(String(localized: .mainMenuMinimize), #selector(NSWindow.performMiniaturize(_:)), "m"))
        menu.addItem(item(String(localized: .mainMenuZoom), #selector(NSWindow.performZoom(_:))))
        menu.addItem(.separator())
        menu.addItem(item(String(localized: .mainMenuBringAllToFront), #selector(NSApplication.arrangeInFront(_:))))
        return menu
    }
}

/// Selectors the editor answers through the responder chain. Declared once
/// so the menu and the responders cannot drift apart.
@objc protocol EditorMenuActions {
    func undo(_ sender: Any?)
    func redo(_ sender: Any?)
    func delete(_ sender: Any?)
    func duplicate(_ sender: Any?)
    func zoomIn(_ sender: Any?)
    func zoomOut(_ sender: Any?)
    func zoomToFit(_ sender: Any?)
    func zoomToActualSize(_ sender: Any?)
    func saveCapture(_ sender: Any?)
    func saveCaptureAs(_ sender: Any?)
    func uploadCapture(_ sender: Any?)
    func pinCapture(_ sender: Any?)
    func copyCapture(_ sender: Any?)
    func printCapture(_ sender: Any?)
}

/// Keeps editor menu items' key equivalents equal to the editor shortcuts.
/// A shortcut without Command, Option or Control is not shown in the menu:
/// the canvas handles it, and only while no text is being typed.
@MainActor
final class EditorMenuShortcuts {
    private let store: LocalShortcutStore
    private var items: [(item: NSMenuItem, command: EditorCommand)] = []
    private var observer: AnyCancellable?

    init(store: LocalShortcutStore) {
        self.store = store
        observer = store.didChange.sink { [weak self] in
            MainActor.assumeIsolated { self?.apply() }
        }
    }

    func bind(_ item: NSMenuItem, to command: EditorCommand) -> NSMenuItem {
        items.append((item, command))
        apply(item, command)
        return item
    }

    private func apply() {
        items.forEach { apply($0.item, $0.command) }
    }

    private func apply(_ item: NSMenuItem, _ command: EditorCommand) {
        guard let shortcut = store.shortcut(for: command), !shortcut.isTypable else {
            item.keyEquivalent = ""
            item.keyEquivalentModifierMask = []
            return
        }
        item.keyEquivalent = shortcut.key
        item.keyEquivalentModifierMask = shortcut.modifiers
    }
}

private final class MenuClosureTarget: NSObject {
    private let body: @MainActor () -> Void

    init(_ body: @escaping @MainActor () -> Void) {
        self.body = body
    }

    @MainActor @objc func run(_ sender: Any?) {
        body()
    }
}
