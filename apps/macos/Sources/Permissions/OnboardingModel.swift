import Combine
import Foundation
import KeyboardShortcuts

/// The welcome guide's steps, in order.
enum OnboardingStep: String, CaseIterable {
    case welcome, permission, shortcuts, tryIt, finish

    var next: OnboardingStep? {
        let all = Self.allCases
        let i = all.firstIndex(of: self)!
        return i + 1 < all.count ? all[i + 1] : nil
    }

    var previous: OnboardingStep? {
        let all = Self.allCases
        let i = all.firstIndex(of: self)!
        return i > 0 ? all[i - 1] : nil
    }

    /// The SF Symbol at the top of the step (Welcome shows the app icon).
    var symbol: String {
        switch self {
        case .welcome: return "hand.wave"
        case .permission: return "rectangle.dashed.badge.record"
        case .shortcuts: return "keyboard"
        case .tryIt: return "viewfinder"
        case .finish: return "menubar.rectangle"
        }
    }
}

/// The welcome guide: a resumable sequence of steps, one on screen at a
/// time. While the first run is unfinished, the current step is stored in
/// `AppSettings`, so it survives the relaunch macOS needs after the Screen
/// Recording permission is granted. A guide reopened after the first run
/// stores nothing, except for that relaunch.
@MainActor
final class OnboardingModel: ObservableObject {
    @Published private(set) var step: OnboardingStep = .welcome {
        didSet {
            if isActive { storeProgress() }
            if step != oldValue { enteredStep() }
        }
    }
    @Published private(set) var isGranted: Bool
    /// True while the guide is open and in progress.
    @Published private(set) var isActive = false
    /// Reopened from the menu or Settings: every step can be passed freely.
    @Published private(set) var isFreelyNavigable = false
    private(set) var hasRequestedOnce = false
    /// Whether the permission was already granted when this process started.
    /// macOS applies a grant to new processes only, so a grant that arrives
    /// later needs a relaunch.
    let wasGrantedAtLaunch: Bool

    @Published private(set) var shortcutChoice: ShortcutChoice?
    /// A capture arrived while the Try it step was showing.
    @Published private(set) var tryItDone = false
    /// The system screenshot keys, read while the shortcuts step is showing.
    @Published private(set) var systemState = SystemShortcutState.held
    /// When the shortcuts step last appeared, for "Continue anyway".
    private var shortcutsShownAt: Date?

    private let permission: ScreenCapturePermission
    let settings: AppSettings
    private let shortcuts: ShortcutStoring
    private let systemShortcuts: SystemShortcutReading
    private let now: () -> Date
    private let pollInterval: TimeInterval
    private var timer: Timer?

    /// "Continue anyway" appears this long after the shortcuts step shows.
    static let continueAnywayDelay: TimeInterval = 30

    init(permission: ScreenCapturePermission, settings: AppSettings,
         shortcuts: ShortcutStoring? = nil,
         systemShortcuts: SystemShortcutReading? = nil,
         now: @escaping () -> Date = Date.init,
         pollInterval: TimeInterval = 1) {
        self.permission = permission
        self.settings = settings
        self.shortcuts = shortcuts ?? KeyboardShortcutsStore()
        self.systemShortcuts = systemShortcuts ?? CarbonSystemShortcuts()
        self.now = now
        self.pollInterval = pollInterval
        let granted = permission.isGranted
        isGranted = granted
        wasGrantedAtLaunch = granted
    }

    // MARK: Launch

    /// Whether the guide opens by itself at launch: until the first run is
    /// finished, or once after Relaunch to Continue. Someone who finished
    /// the old or the new first run is not shown it again, even if they
    /// reopened the guide and closed it midway.
    static func shouldShowAtLaunch(settings: AppSettings) -> Bool {
        !settings.hasCompletedOnboarding || settings.onboardingRelaunching
    }

    // MARK: Navigation

    /// Opens the guide. `nil` resumes the stored step, else Welcome.
    /// `freelyNavigable` (a reopened guide) lets every step be passed
    /// without doing it.
    func start(at requested: OnboardingStep?, freelyNavigable: Bool = false) {
        if !isActive {
            // A new walk through the guide starts without the last one's
            // choice and capture.
            shortcutChoice = nil
            tryItDone = false
        }
        isFreelyNavigable = freelyNavigable
        isActive = true
        var resumed = requested ?? settings.onboardingStep ?? .welcome
        // Resuming at the permission step in a process that already has the
        // permission: the app was restarted some other way than Relaunch to
        // Continue (macOS's own prompt, or the user quit and reopened it).
        // The step is done; go on to the shortcuts.
        if requested == nil && resumed == .permission && wasGrantedAtLaunch {
            resumed = .shortcuts
        }
        step = resumed
        settings.onboardingRelaunching = false
        if settings.hasCompletedOnboarding {
            // A guide reopened after the first run is a walk-through, not a
            // first run: nothing is kept for the next launch. A step stored
            // for a relaunch is used once, here.
            settings.onboardingStep = nil
        } else {
            storeProgress()
        }
        refresh()
    }

    /// Progress is kept only while the first run is unfinished.
    private func storeProgress() {
        guard !settings.hasCompletedOnboarding else { return }
        settings.onboardingStep = step
    }

    /// The guide opened again from the status menu or Settings › About.
    func reopen() {
        start(at: .welcome, freelyNavigable: true)
    }

    /// Whether the relaunch is the way on from the permission step: granted,
    /// but only since this process started.
    var needsRelaunch: Bool { isGranted && !wasGrantedAtLaunch }

    var canContinue: Bool {
        switch step {
        case .welcome, .tryIt, .finish: return true
        case .permission: return isGranted && !needsRelaunch
        case .shortcuts: return isFreelyNavigable || shortcutsSatisfied
        }
    }

    var canGoBack: Bool { step != .welcome }

    func advance() {
        guard canContinue else { return }
        forceAdvance()
    }

    func back() {
        guard let previous = step.previous else { return }
        step = previous
        refresh()
    }

    /// Moves on without the step's own condition ("Continue anyway").
    func forceAdvance() {
        if let next = step.next {
            step = next
            refresh()
        } else {
            finish()
        }
    }

    /// "Skip for now" on the permission step: ends the guide without
    /// completing it, so it shows again at the next launch.
    func skipPermission() {
        isActive = false
        settings.onboardingStep = nil
    }

    /// Done: the guide is complete and no step is stored.
    func finish() {
        isActive = false
        settings.hasCompletedOnboarding = true
        settings.onboardingStep = nil
    }

    /// The window closed without Done. Progress is kept, except on the last
    /// step, where closing counts as Done.
    func windowClosed() {
        if step == .finish && isActive {
            finish()
        } else {
            isActive = false
        }
    }

    /// Before relaunching for the permission: the guide resumes at the
    /// shortcuts step in the new process (once, even after the first run).
    func willRelaunch() {
        settings.onboardingStep = .shortcuts
        settings.onboardingRelaunching = true
    }

    /// A capture was refused for lack of the permission: open at that step.
    func permissionNeeded() {
        start(at: .permission)
    }

    // MARK: Try it

    /// Any capture presented while Try it is showing completes it, whether
    /// it came from the key or the menu.
    func captureWasPresented() {
        guard isActive, step == .tryIt else { return }
        tryItDone = true
    }

    /// The area-capture key the user actually has, read live; nil when none
    /// is set (the step then points to the menu bar icon).
    var tryItShortcut: String? {
        shortcuts.shortcut(for: .captureArea)?.description
    }

    /// The footer's main button.
    var continueTitle: String {
        switch step {
        case .tryIt: return tryItDone ? "Continue" : "Skip"
        case .finish: return "Done"
        case .welcome: return "Get Started"
        case .permission, .shortcuts: return "Continue"
        }
    }

    private func enteredStep() {
        if step == .shortcuts {
            shortcutsShownAt = now()
        }
    }

    // MARK: Shortcuts step

    func choose(_ choice: ShortcutChoice) {
        shortcutChoice = choice
        switch choice {
        case .replaceSystem: readSystemShortcuts(force: true)
        case .alongside: giveBackClaimedKeys()
        }
    }

    /// Assigns ⇧⌘3 to Capture Fullscreen, ⇧⌘4 to Capture Area and ⇧⌘5 to
    /// All-In-One, each only if macOS no longer uses it and the action still has its factory
    /// default (a shortcut the user recorded is never replaced). Returns
    /// the actions that were assigned.
    @discardableResult
    func claimFreeSystemKeys() -> [KeyboardShortcuts.Name] {
        var assigned: [KeyboardShortcuts.Name] = []
        for key in SystemScreenshotKey.allCases where isFree(key) {
            let name = key.action
            let current = shortcuts.shortcut(for: name)
            guard current != key.shortcut, current == name.initialShortcut else { continue }
            shortcuts.setShortcut(key.shortcut, for: name)
            assigned.append(name)
            if !settings.claimedSystemShortcuts.contains(name.rawValue) {
                settings.claimedSystemShortcuts.append(name.rawValue)
            }
        }
        if !assigned.isEmpty { objectWillChange.send() }
        return assigned
    }

    /// "Alongside" after the app took ⇧⌘3, ⇧⌘4 or ⇧⌘5: each action the app
    /// itself moved onto a system key goes back to its default (⌥⇧3, ⌥⇧4, ⌥⇧5),
    /// so the two sets of keys work side by side. An action whose shortcut
    /// was changed since, or that the user put on the key by hand, is left
    /// alone.
    private func giveBackClaimedKeys() {
        let claimed = settings.claimedSystemShortcuts
        guard !claimed.isEmpty else { return }
        for key in SystemScreenshotKey.allCases where claimed.contains(key.action.rawValue) {
            let name = key.action
            if shortcuts.shortcut(for: name) == key.shortcut {
                shortcuts.setShortcut(name.initialShortcut, for: name)
            }
        }
        settings.claimedSystemShortcuts = []
        objectWillChange.send()
    }

    func status(of key: SystemScreenshotKey) -> SystemKeyStatus {
        guard isFree(key) else { return .heldBySystem }
        let current = shortcuts.shortcut(for: key.action)
        if current == key.shortcut { return .yours }
        if current != key.action.initialShortcut {
            return .keptCustom(current.map { $0.description } ?? "none")
        }
        return .free
    }

    private func isFree(_ key: SystemScreenshotKey) -> Bool {
        switch key {
        case .fullscreen: return systemState.fullscreenFree
        case .area: return systemState.areaFree
        case .allInOne: return systemState.allInOneFree
        }
    }

    /// Replace: the keys are the app's, or freed while the user keeps their
    /// own shortcut for that action. Alongside: nothing to do.
    var shortcutsSatisfied: Bool {
        switch shortcutChoice {
        case nil: return false
        case .alongside: return true
        case .replaceSystem:
            return SystemScreenshotKey.allCases.allSatisfy { key in
                switch status(of: key) {
                case .yours, .keptCustom: return true
                case .heldBySystem, .free: return false
                }
            }
        }
    }

    /// Shown on the shortcuts step once one key is the app's, or after
    /// `continueAnywayDelay`, when replacing is chosen but not finished.
    var showsContinueAnyway: Bool {
        guard step == .shortcuts, shortcutChoice == .replaceSystem, !canContinue else { return false }
        if SystemScreenshotKey.allCases.contains(where: { status(of: $0) == .yours }) { return true }
        guard let shown = shortcutsShownAt else { return false }
        return now().timeIntervalSince(shown) >= Self.continueAnywayDelay
    }

    /// Reads the system table (shortcuts step only) and, when replacing is
    /// chosen and the table changed, takes the keys that are free.
    private func readSystemShortcuts(force: Bool = false) {
        let state = systemShortcuts.screenshotState()
        let changed = state != systemState
        if changed { systemState = state }
        if shortcutChoice == .replaceSystem && (changed || force) {
            claimFreeSystemKeys()
        }
    }

    // MARK: Permission

    /// The first tap asks macOS (which shows its prompt once); after that the
    /// system will not prompt again, so later taps open System Settings.
    func grantTapped() {
        if hasRequestedOnce {
            permission.openSystemSettings()
        } else {
            hasRequestedOnce = true
            permission.request()
        }
        refresh()
    }

    /// Re-reads the permission. Called by the poll timer and by tests.
    func refresh() {
        let granted = permission.isGranted
        if granted != isGranted {
            isGranted = granted
        }
        if isActive && step == .shortcuts {
            readSystemShortcuts()
            // "Continue anyway" depends on the time on the step.
            objectWillChange.send()
        }
    }

    /// Polls while the window is open, so the status updates when the user
    /// flips the switch in System Settings.
    func startPolling() {
        guard timer == nil else { return }
        let timer = Timer(timeInterval: pollInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stopPolling() {
        timer?.invalidate()
        timer = nil
    }
}
