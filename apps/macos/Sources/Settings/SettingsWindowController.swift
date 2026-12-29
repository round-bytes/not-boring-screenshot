import AppKit
import SwiftUI

/// The tabs of the settings window, in toolbar order.
enum SettingsTab: String, CaseIterable {
    case general, wallpaper, shortcuts, quickAccess, recording, screenshots, annotate, cloud, advanced, about

    var title: String {
        switch self {
        case .general: return String(localized: .settingsTabGeneral)
        case .wallpaper: return String(localized: .settingsTabWallpaper)
        case .shortcuts: return String(localized: .settingsTabShortcuts)
        case .quickAccess: return String(localized: .settingsTabQuickAccess)
        case .recording: return String(localized: .settingsTabRecording)
        case .screenshots: return String(localized: .settingsTabScreenshots)
        case .annotate: return String(localized: .settingsTabAnnotate)
        case .cloud: return String(localized: .settingsTabCloud)
        case .advanced: return String(localized: .settingsTabAdvanced)
        case .about: return String(localized: .settingsTabAbout)
        }
    }

    var glyph: Icon.Role {
        switch self {
        case .general: return .generalTab
        case .wallpaper: return .wallpaperTab
        case .shortcuts: return .shortcutsTab
        case .quickAccess: return .quickAccessTab
        case .recording: return .recordingTab
        case .screenshots: return .screenshotsTab
        case .annotate: return .annotateTab
        case .cloud: return .cloudTab
        case .advanced: return .advancedTab
        case .about: return .aboutTab
        }
    }

}

/// The tab view controller of the settings window, which says when a tab has
/// been chosen.
private final class SettingsTabs: NSTabViewController {
    var didSelect: ((NSTabViewItem?) -> Void)?

    override func tabView(_ tabView: NSTabView, didSelect tabViewItem: NSTabViewItem?) {
        super.tabView(tabView, didSelect: tabViewItem)
        didSelect?(tabViewItem)
    }
}

/// A standard toolbar-style preferences window with one SwiftUI view per
/// tab. Every tab is shown: Cloud is where uploads are set up.
@MainActor
final class SettingsWindowController: NSWindowController, NSWindowDelegate {
    private unowned let environment: AppEnvironment
    private let tabs = SettingsTabs()

    init(environment: AppEnvironment) {
        self.environment = environment
        tabs.tabStyle = .toolbar
        let window = NSWindow(contentViewController: tabs)
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.toolbarStyle = .preference
        super.init(window: window)
        window.delegate = self

        for tab in SettingsTab.allCases {
            let controller = NSHostingController(rootView: Self.view(for: tab, environment: environment))
            controller.sizingOptions = [.preferredContentSize]
            controller.title = tab.title
            let item = NSTabViewItem(viewController: controller)
            item.label = tab.title
            item.image = Icon.image(tab.glyph, tab.title, for: .tab)
            item.identifier = tab.rawValue
            tabs.addTabViewItem(item)
        }
        // Set after the tabs are added, so only a person's choice (or
        // `select`) counts.
        tabs.didSelect = { [weak self] item in
            self?.tabChosen(item?.identifier as? String)
        }
        // The browser has the screen during a sign-in; once it ends, Settings
        // comes back on the Cloud tab to say how it went. Leaving that tab
        // does not end a sign-in that waits.
        environment.cloudSettings?.onSignInEnded = { [weak self] in
            guard let self, self.isOpen else { return }
            self.selectKeepingCloudStatus()
            self.bringForward()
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
                                         scrollingShortcuts: environment.scrollingShortcuts, isCloudAvailable: environment.isCloudAvailable, settings: settings,
                                         takeSystemKeys: { environment.takeSystemKeys() },
                                         onRestored: { environment.notices.show(.success(String(localized: .noticeShortcutsRestored))) }))
        case .quickAccess:
            return AnyView(QuickAccessPane(settings: settings, isCloudAvailable: environment.isCloudAvailable))
        case .screenshots: return AnyView(ScreenshotsPane(settings: settings))
        case .cloud:
            // The app hands in a model over its upload services; an
            // environment made without one (in tests) shows an empty pane.
            guard let model = environment.cloudSettings else { return AnyView(Pane {}) }
            return AnyView(CloudPane(model: model))
        case .advanced: return AnyView(AdvancedPane(settings: settings))
        case .annotate: return AnyView(AnnotatePane(settings: settings))
        case .about: return AnyView(AboutPane(actions: environment))
        case .recording:
            return AnyView(RecordingPane(settings: settings, switches: RecordingSwitches(settings: settings, access: environment.recordingAccess),
                                         microphones: environment.inputs.microphones))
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
        let before = selectedTabIdentifier
        if let tab { select(tab) }
        if !isOpen {
            isOpen = true
            environment.regularWindowDidOpen()
            window.center()
        }
        // Choosing another tab has told it already; a tab that stays
        // selected is told here that it is shown again.
        if selectedTabIdentifier == before, before == SettingsTab.cloud.rawValue {
            cloudTabShown()
        }
        ScreenPresence.show(self)
        ScreenPresence.activateApp()
    }

    /// The Cloud tab asks again where its accounts stand each time it is
    /// shown, and forgets what was typed in it once another tab is chosen.
    private func tabChosen(_ identifier: String?) {
        if identifier == SettingsTab.cloud.rawValue {
            if !keepsCloudStatus { cloudTabShown() }
        } else {
            environment.cloudSettings?.forgetTypedSecrets()
        }
    }

    /// While set, choosing the Cloud tab does not ask the services again.
    private var keepsCloudStatus = false

    /// The Cloud tab, with the status a sign-in has just set: asking the
    /// services again would put "not connected" in place of a refusal.
    private func selectKeepingCloudStatus() {
        keepsCloudStatus = true
        defer { keepsCloudStatus = false }
        select(.cloud)
    }

    private func cloudTabShown() {
        guard let model = environment.cloudSettings else { return }
        Task { await model.refresh() }
    }

    /// Between `show` and the window closing (`isVisible` stays false under
    /// the test runner).
    private(set) var isOpen = false

    /// Brings the app forward with this window in front. Replaceable for
    /// tests, under which nothing comes forward anyway.
    lazy var bringForward: () -> Void = { [weak self] in
        guard let self else { return }
        ScreenPresence.show(self)
        ScreenPresence.activateApp()
    }

    func windowWillClose(_ notification: Notification) {
        isOpen = false
        environment.cloudSettings?.forgetTypedSecrets()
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
