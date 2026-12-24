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

    /// Where the window `id` is, in global AppKit points; nil while it is not
    /// on the screen: minimised, hidden or in another space.
    nonisolated static func frame(of id: CGWindowID) -> CGRect? {
        frame(in: listed(id), primaryScreenHeight: CGDisplayBounds(CGMainDisplayID()).height)
    }

    nonisolated static func frame(in list: [[String: Any]], primaryScreenHeight: CGFloat) -> CGRect? {
        guard let window = list.first, window[kCGWindowIsOnscreen as String] as? Bool == true,
              let bounds = window[kCGWindowBounds as String] as? NSDictionary, let frame = CGRect(dictionaryRepresentation: bounds) else { return nil }
        return Geometry.appKitRect(fromCG: frame, primaryScreenHeight: primaryScreenHeight)
    }

    /// A window that is hidden or minimised still counts.
    nonisolated static func isOpen(_ id: CGWindowID) -> Bool { !listed(id).isEmpty }

    /// What the system says about the window `id`; nothing once it is closed.
    private nonisolated static func listed(_ id: CGWindowID) -> [[String: Any]] {
        CGWindowListCopyWindowInfo(.optionIncludingWindow, id) as? [[String: Any]] ?? []
    }
}
