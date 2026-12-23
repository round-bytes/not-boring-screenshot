import AppKit
import SwiftUI

/// The tabs of the settings window, in toolbar order.
enum SettingsTab: String, CaseIterable {
    case general, wallpaper, shortcuts, quickAccess, recording, screenshots, annotate, cloud, advanced, about

    var title: String {
        switch self {
        case .general: return "General"
        case .wallpaper: return "Wallpaper"
        case .shortcuts: return "Shortcuts"
        case .quickAccess: return "Quick Access"
        case .recording: return "Recording"
        case .screenshots: return "Screenshots"
        case .annotate: return "Annotate"
        case .cloud: return "Cloud"
        case .advanced: return "Advanced"
        case .about: return "About"
        }
    }

    var symbolName: String {
        switch self {
        case .general: return "gearshape"
        case .wallpaper: return "photo"
        case .shortcuts: return "keyboard"
        case .quickAccess: return "rectangle.on.rectangle"
        case .recording: return "record.circle"
        case .screenshots: return "camera.viewfinder"
        case .annotate: return "pencil.tip.crop.circle"
        case .cloud: return "icloud"
        case .advanced: return "gearshape.2"
        case .about: return "info.circle"
        }
    }

    /// Tabs whose pane is not built yet. A tab appears once at least one of
    /// its settings works: Recording arrives with screen recording, Annotate
    /// and Advanced with their settings.
    private static let unbuilt: Set<SettingsTab> = [.recording]

    /// Whether the tab is shown. Cloud follows the upload switch.
    func isAvailable(cloud: Bool) -> Bool {
        if Self.unbuilt.contains(self) { return false }
        if self == .cloud { return cloud }
        return true
    }

    /// With cloud upload off, as in this build.
    var isAvailable: Bool { isAvailable(cloud: false) }

    static func available(cloud: Bool) -> [SettingsTab] {
        allCases.filter { $0.isAvailable(cloud: cloud) }
    }

    static var available: [SettingsTab] { available(cloud: false) }
}

/// A standard toolbar-style preferences window with one SwiftUI view per tab.
@MainActor
final class SettingsWindowController: NSWindowController, NSWindowDelegate {
    private unowned let environment: AppEnvironment
    private let tabs = NSTabViewController()

    init(environment: AppEnvironment) {
        self.environment = environment
        tabs.tabStyle = .toolbar
        let window = NSWindow(contentViewController: tabs)
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.toolbarStyle = .preference
        super.init(window: window)
        window.delegate = self

        for tab in SettingsTab.available(cloud: environment.isCloudAvailable) {
            let controller = NSHostingController(rootView: Self.view(for: tab, environment: environment))
            controller.sizingOptions = [.preferredContentSize]
            controller.title = tab.title
            let item = NSTabViewItem(viewController: controller)
            item.label = tab.title
            item.image = Icon.image(tab.symbolName, tab.title, for: .tab)
            item.identifier = tab.rawValue
            tabs.addTabViewItem(item)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    static func view(for tab: SettingsTab, environment: AppEnvironment) -> AnyView {
        let settings = environment.settings
        switch tab {
        case .general:
            return AnyView(GeneralPane(settings: settings, sound: environment.sound,
                                       isCloudAvailable: environment.isCloudAvailable))
        case .wallpaper: return AnyView(WallpaperPane(settings: settings))
        case .shortcuts:
            return AnyView(ShortcutsPane(editorShortcuts: environment.editorShortcuts, recordingShortcuts: environment.recordingShortcuts,
                                         isCloudAvailable: environment.isCloudAvailable, settings: settings))
        case .quickAccess:
            return AnyView(QuickAccessPane(settings: settings, isCloudAvailable: environment.isCloudAvailable))
        case .screenshots: return AnyView(ScreenshotsPane(settings: settings))
        case .cloud: return AnyView(CloudPane())
        case .advanced: return AnyView(AdvancedPane(settings: settings))
        case .annotate: return AnyView(AnnotatePane(settings: settings))
        case .about: return AnyView(AboutPane(actions: environment))
        case .recording:
            // Not built yet; `isAvailable` keeps them out of the window.
            return AnyView(EmptyView())
        }
    }

    /// The identifiers of the tabs the window shows, in order.
    var tabIdentifiers: [String] {
        tabs.tabViewItems.compactMap { $0.identifier as? String }
    }

    /// The identifier of the selected tab.
    var selectedTabIdentifier: String? {
        let index = tabs.selectedTabViewItemIndex
        guard tabs.tabViewItems.indices.contains(index) else { return nil }
        return tabs.tabViewItems[index].identifier as? String
    }

    /// Selects a tab by identifier; a tab the window does not show is ignored.
    func select(_ tab: SettingsTab) {
        let index = tabs.tabView.indexOfTabViewItem(withIdentifier: tab.rawValue)
        guard index != NSNotFound else { return }
        tabs.selectedTabViewItemIndex = index
    }

    /// Shows the window, optionally on a given tab, and brings it to the front.
    func show(tab: SettingsTab? = nil) {
        guard let window else { return }
        if let tab { select(tab) }
        if !isOpen {
            isOpen = true
            environment.regularWindowDidOpen()
            window.center()
        }
        ScreenPresence.show(self)
        ScreenPresence.activateApp()
    }

    /// Between `show` and the window closing (`isVisible` stays false under
    /// the test runner).
    private(set) var isOpen = false

    func windowWillClose(_ notification: Notification) {
        isOpen = false
        environment.setControlVariantsPaused(false, for: .settingsWindow)
        environment.regularWindowDidClose()
    }

    // While Settings has the keyboard a shortcut may be being recorded, and
    // the Control variants' hot keys would swallow ⌃-combinations.
    func windowDidBecomeKey(_ notification: Notification) {
        environment.setControlVariantsPaused(true, for: .settingsWindow)
    }

    func windowDidResignKey(_ notification: Notification) {
        environment.setControlVariantsPaused(false, for: .settingsWindow)
    }
}
