import AppKit

/// What a capture shows, for its name: the app, and its window's title.
struct CaptureSource: Equatable {
    var appName = ""
    var windowTitle = ""

    init(appName: String = "", windowTitle: String = "") {
        self.appName = appName
        self.windowTitle = windowTitle
    }

    init(window: WindowInfo) {
        self.init(appName: window.appName, windowTitle: window.title)
    }

    /// The window in front, of an app other than this one.
    static func front() -> CaptureSource? {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
        return front(in: list ?? [], ownProcess: ProcessInfo.processInfo.processIdentifier)
    }

    /// `list` is the window server's, front to back.
    static func front(in list: [[String: Any]], ownProcess: pid_t) -> CaptureSource? {
        list.first { window in
            window[kCGWindowLayer as String] as? Int == 0 && window[kCGWindowOwnerPID as String] as? pid_t != ownProcess
        }.map { window in
            CaptureSource(appName: window[kCGWindowOwnerName as String] as? String ?? "", windowTitle: window[kCGWindowName as String] as? String ?? "")
        }
    }
}
