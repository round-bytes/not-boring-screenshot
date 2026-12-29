import AppKit

/// Whether a scrolling capture scrolls by itself. macOS has to let the app do
/// that, and is asked when it is first turned on, after a sentence of ours.
@MainActor
final class AutoScrollSwitch {
    /// Says why macOS will ask; false when the user would rather not.
    typealias Explaining = @MainActor () -> Bool

    private let settings: AppSettings
    private let access: SettingsAccess
    private let notices: NoticePresenting
    private let explain: Explaining
    private let openSettings: @MainActor () -> Void
    /// It was turned on or off.
    var onChange: (() -> Void)?
    /// Runs what it is given with nothing of ours in front.
    var aside: (() async -> Void) async -> Void = { await $0() }
    /// Ends the choice that is going on: it would cover what the user has to
    /// see.
    var leave: () -> Void = {}
    private var isAsking = false

    init(_ settings: AppSettings, permission: SettingsPermission, notices: NoticePresenting, explain: @escaping Explaining = AutoScrollSwitch.ask,
         openSettings: @escaping @MainActor () -> Void = { SystemSettingsLinks.open(SystemSettingsLinks.accessibility, fallback: SystemSettingsLinks.privacy) }) {
        self.settings = settings
        access = SettingsAccess(permission)
        self.notices = notices
        self.explain = explain
        self.openSettings = openSettings
    }

    var isOn: Bool { settings.scrollingAutoScroll }

    /// What was allowed once may not be any more: then it is off again.
    func check() {
        if isOn { turnOn(access.refusal) }
    }

    func press() {
        guard !isAsking else { return }
        guard !isOn else { return set(false) }
        guard access.needsToAsk else { return turnOn(access.refusal) }
        isAsking = true
        Task {
            defer { isAsking = false }
            var refusal: PermissionRefusal?, isWanted = false
            await aside {
                isWanted = explain()
                guard isWanted else { return }
                refusal = access.ask()
                // The question is still on the screen, and stays visible.
                if refusal == .asking { leave() }
            }
            if isWanted { turnOn(refusal) }
        }
    }

    private func turnOn(_ refusal: PermissionRefusal?) {
        set(refusal == nil)
        guard let refusal else { return }
        let open = Notice.Action(title: String(localized: .settingsRecordingOpenSystemSettings), name: String(localized: .scrollingOpenAccessibility)) { [weak self] in
            self?.leave()
            self?.openSettings()
        }
        notices.show(Notice(title: String(localized: .scrollingAutoScrollOff), detail: refusal == .asking
                                ? String(localized: .scrollingAllowThenRetry)
                                : String(localized: .scrollingNotAllowed),
                            role: .captureScrolling, action: refusal == .refused ? open : nil, seconds: Notice.long))
    }

    private func set(_ isOn: Bool) {
        settings.scrollingAutoScroll = isOn
        onChange?()
    }

    /// Before the system's own question, which does not say what it is for.
    private static func ask() -> Bool {
        let alert = NSAlert()
        alert.messageText = String(localized: .scrollingTurnOnQuestion)
        alert.informativeText = String(localized: .scrollingTurnOnDetail)
        alert.addButton(withTitle: String(localized: .onboardingContinue))
        alert.addButton(withTitle: String(localized: .scrollingNotNow))
        return ScreenPresence.runModal(alert) == .alertFirstButtonReturn
    }
}
