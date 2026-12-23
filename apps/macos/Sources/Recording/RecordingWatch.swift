import AppKit

/// Notices when the display or the window being recorded goes away, or the
/// Mac is about to sleep. Until then an idle Mac and its display stay awake.
@MainActor
final class RecordingWatch: RecordingWatching {
    private let displays: DisplayIdentifying
    private let windowExists: (CGWindowID) -> Bool
    private let screens: NotificationCenter, workspace: NotificationCenter
    private let ticker: Ticking
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var activity: NSObjectProtocol?

    init(displays: DisplayIdentifying = SystemDisplays(), windowExists: @escaping (CGWindowID) -> Bool = RecordingWatch.isOpen,
         screens: NotificationCenter = .default, workspace: NotificationCenter = NSWorkspace.shared.notificationCenter, ticker: Ticking? = nil) {
        self.displays = displays
        self.windowExists = windowExists
        self.screens = screens
        self.workspace = workspace
        self.ticker = ticker ?? SecondTicker()
    }

    func watch(_ target: RecordingTarget, onEnd: @escaping (RecordingEnd) -> Void) {
        stop()
        activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleDisplaySleepDisabled], reason: "Recording the screen")
        observe(workspace, NSWorkspace.willSleepNotification) { onEnd(.sleep) }
        if let id = target.displayID {
            observe(screens, NSApplication.didChangeScreenParametersNotification) { [displays] in
                if displays.frame(for: id) == nil { onEnd(.displayGone) }
            }
        }
        if case .window(let window) = target {
            ticker.start { [windowExists] in
                if !windowExists(window.id) { onEnd(.windowClosed) }
            }
        }
    }

    func stop() {
        observers.forEach { $0.removeObserver($1) }
        observers = []
        ticker.stop()
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
    }

    private func observe(_ center: NotificationCenter, _ name: Notification.Name, _ work: @escaping @MainActor () -> Void) {
        observers.append((center, center.addObserver(forName: name, object: nil, queue: .main) { _ in MainActor.assumeIsolated { work() } }))
    }

    /// A window that is hidden or minimised still counts.
    nonisolated static func isOpen(_ id: CGWindowID) -> Bool {
        !((CGWindowListCopyWindowInfo(.optionIncludingWindow, id) as? [[String: Any]])?.isEmpty ?? true)
    }
}
