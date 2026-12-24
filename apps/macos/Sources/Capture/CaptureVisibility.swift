import AppKit

/// A borderless window of this app that is part of what the user is looking
/// at (a pinned image), so it shows in captures like any other window.
protocol AppearsInCaptures: NSWindow {}

/// One that is there for a recording to show: the recording does not start
/// without it.
protocol MadeForRecordings: AppearsInCaptures {}

/// Which of this app's own windows show in a capture. The editor, Settings,
/// the guide and pinned images do, like any app's windows. The chrome of
/// capturing itself (the selection overlay, the quick-access cards) never
/// does.
@MainActor
enum CaptureVisibility {
    static func appearsInCaptures(_ window: NSWindow) -> Bool {
        window.styleMask.contains(.titled) || window is AppearsInCaptures
    }

    /// The visible windows of this app that a capture keeps.
    static func capturedWindowIDs(among windows: [NSWindow]) -> Set<CGWindowID> {
        Set(windows.filter { $0.isVisible && $0.windowNumber > 0 && appearsInCaptures($0) }
            .map { CGWindowID($0.windowNumber) })
    }
}
