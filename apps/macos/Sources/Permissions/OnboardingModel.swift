import Combine
import Foundation
import KeyboardShortcuts

/// The welcome guide's steps, in order.
enum OnboardingStep: String, CaseIterable {
    case welcome, permission, defaultTool, systemKeys, launchAtLogin, desktopIcons, cloud, tweak, ready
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
        }
    }
    @Published private(set) var isGranted: Bool
    /// True while the guide is open and in progress.
    @Published private(set) var isActive = false
    private(set) var hasRequestedOnce = false
    /// Whether the permission was already granted when this process started.
    /// macOS applies a grant to new processes only, so a grant that arrives
    /// later needs a relaunch.
    let wasGrantedAtLaunch: Bool

    @Published private(set) var shortcutChoice: ShortcutChoice?
    /// The system screenshot keys, read while a shortcut step is showing or
    /// the app is waiting for them.
    @Published private(set) var systemState = SystemShortcutState.held
    /// Whether this walk asks to be the default screenshot tool, which also
    /// asks about opening at login. Fixed when the walk starts, so that
    /// taking the keys does not bring the login question back.
    private var asksForDefaultTool = false

    private let permission: ScreenCapturePermission
    let settings: AppSettings
    /// Whether this build can upload, and so asks where to.
    private let offersCloud: Bool
    private let shortcuts: ShortcutStoring
    private let systemShortcuts: SystemShortcutReading
    private let pollInterval: TimeInterval
    private var timer: Timer?
    /// Whether the guide's window is open and being kept up to date.
    private var isWindowOpen = false

    /// How often the system keys are read once the window is closed.
    private static let idlePollInterval: TimeInterval = 5

    init(permission: ScreenCapturePermission, settings: AppSettings,
         shortcuts: ShortcutStoring? = nil,
         systemShortcuts: SystemShortcutReading? = nil,
         offersCloud: Bool = true,
         pollInterval: TimeInterval = 1) {
        self.permission = permission
        self.settings = settings
        self.offersCloud = offersCloud
        self.shortcuts = shortcuts ?? KeyboardShortcutsStore()
        self.systemShortcuts = systemShortcuts ?? CarbonSystemShortcuts()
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
    func start(at requested: OnboardingStep?) {
        let isNewWalk = !isActive
        // A new walk starts without the last one's choice.
        if isNewWalk { shortcutChoice = nil }
        isActive = true
        var resumed = requested ?? settings.onboardingStep ?? .welcome
        // Resuming at the permission step in a process that already has the
        // permission: the app was restarted some other way than Relaunch to
        // Continue (macOS's own prompt, or the user quit and reopened it).
        // The step is done; go on.
        if requested == nil && resumed == .permission && wasGrantedAtLaunch {
            resumed = stepAfterPermission
        }
        if isNewWalk { asksForDefaultTool = hasKeyToTake }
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

    private var stepAfterPermission: OnboardingStep { hasKeyToTake ? .defaultTool : .launchAtLogin }

    /// Progress is kept only while the first run is unfinished.
    private func storeProgress() {
        guard !settings.hasCompletedOnboarding else { return }
        settings.onboardingStep = step
    }

    /// The guide opened again from the status menu or Settings › About.
    func reopen() {
        start(at: .welcome)
    }

    /// Whether the relaunch is the way on from the permission step: granted,
    /// but only since this process started.
    var needsRelaunch: Bool { isGranted && !wasGrantedAtLaunch }

    /// The steps of this walk. Screen Recording is asked for only when the
    /// app does not have it, the instructions for System Settings only when
    /// macOS still holds a key the user said the app should take, and opening
    /// at login on its own only when the default tool question did not ask.
    var steps: [OnboardingStep] {
        OnboardingStep.allCases.filter {
            if $0 == step { return true }
            switch $0 {
            case .permission: return !wasGrantedAtLaunch || !isGranted
            case .defaultTool: return asksForDefaultTool
            case .systemKeys: return shortcutChoice == .replaceSystem && hasKeyToTake
            case .launchAtLogin: return !asksForDefaultTool
            case .cloud: return offersCloud
            case .welcome, .desktopIcons, .tweak, .ready: return true
            }
        }
    }

    /// Only the permission holds the guide up.
    var canContinue: Bool {
        step != .permission || (isGranted && !needsRelaunch)
    }

    func advance() {
        guard canContinue else { return }
        let all = steps
        if let at = all.firstIndex(of: step), at + 1 < all.count {
            step = all[at + 1]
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

    /// The last step's button: the guide is complete and no step is stored.
    func finish() {
        isActive = false
        settings.hasCompletedOnboarding = true
        settings.onboardingStep = nil
    }

    /// The window closed without finishing. Progress is kept, except on the
    /// last step, where closing counts as finishing.
    func windowClosed() {
        if step == .ready && isActive {
            finish()
        } else {
            isActive = false
        }
    }

    /// Before relaunching for the permission: the guide resumes after that
    /// step in the new process (once, even after the first run).
    func willRelaunch() {
        settings.onboardingStep = stepAfterPermission
        settings.onboardingRelaunching = true
    }

    /// A capture was refused for lack of the permission: open at that step.
    func permissionNeeded() {
        start(at: .permission)
    }

    /// The key the user has for an action now, for the last step's picture.
    func shortcutText(for name: KeyboardShortcuts.Name) -> String? {
        shortcuts.shortcut(for: name)?.description
    }

    // MARK: Shortcuts

    /// Called when the app took keys macOS let go of. That may be long after
    /// it was asked to.
    var onKeysTaken: (([SystemScreenshotKey]) -> Void)?

    func choose(_ choice: ShortcutChoice) {
        shortcutChoice = choice
        switch choice {
        case .replaceSystem:
            settings.wantsSystemShortcuts = true
            readSystemShortcuts(force: true)
        case .alongside:
            settings.wantsSystemShortcuts = false
            giveBackClaimedKeys()
        }
    }

    /// Settings › Shortcuts › Use System Default Shortcuts: takes the keys
    /// macOS has let go of and waits for the rest. False while it holds one.
    @discardableResult
    func takeSystemKeys() -> Bool {
        choose(.replaceSystem)
        resumeWaitingForSystemKeys()
        return areSystemKeysTaken
    }

    /// The system keys whose action still has its factory default, so the key
    /// is still to be taken. A shortcut the user recorded is left alone.
    private var keysToTake: [SystemScreenshotKey] {
        SystemScreenshotKey.allCases.filter { shortcuts.shortcut(for: $0.action) == $0.action.initialShortcut }
    }

    private var hasKeyToTake: Bool { !keysToTake.isEmpty }

    /// Whether nothing is left to take.
    var areSystemKeysTaken: Bool { keysToTake.isEmpty }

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
        if !assigned.isEmpty {
            objectWillChange.send()
            onKeysTaken?(SystemScreenshotKey.allCases.filter { assigned.contains($0.action) })
        }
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

    private func isFree(_ key: SystemScreenshotKey) -> Bool {
        switch key {
        case .fullscreen: return systemState.fullscreenFree
        case .area: return systemState.areaFree
        case .allInOne: return systemState.allInOneFree
        }
    }

    /// Reads the system table and takes the keys that are free, if the app is
    /// meant to have them. Once none is left to take, the app stops waiting.
    private func readSystemShortcuts(force: Bool = false) {
        let state = systemShortcuts.screenshotState()
        let changed = state != systemState
        if changed { systemState = state }
        guard settings.wantsSystemShortcuts else { return }
        if changed || force { claimFreeSystemKeys() }
        if keysToTake.isEmpty { settings.wantsSystemShortcuts = false }
    }

    /// At launch: the user asked for the keys and macOS had not let go of
    /// them yet, so take any that are free now and keep watching.
    func resumeWaitingForSystemKeys() {
        guard settings.wantsSystemShortcuts else { return }
        readSystemShortcuts(force: true)
        if settings.wantsSystemShortcuts && timer == nil { schedule(every: Self.idlePollInterval) }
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
        if settings.wantsSystemShortcuts || (isActive && (step == .defaultTool || step == .systemKeys)) {
            readSystemShortcuts()
        }
        if !isWindowOpen && !settings.wantsSystemShortcuts { cancelTimer() }
    }

    /// Polls while the window is open, so the status updates when the user
    /// flips the switch in System Settings.
    func startPolling() {
        isWindowOpen = true
        schedule(every: pollInterval)
    }

    /// The window closed. Polling goes on, slowly, only while the app is
    /// still waiting for macOS to let go of a key.
    func stopPolling() {
        isWindowOpen = false
        cancelTimer()
        if settings.wantsSystemShortcuts { schedule(every: Self.idlePollInterval) }
    }

    private func schedule(every interval: TimeInterval) {
        cancelTimer()
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func cancelTimer() {
        timer?.invalidate()
        timer = nil
    }
}
