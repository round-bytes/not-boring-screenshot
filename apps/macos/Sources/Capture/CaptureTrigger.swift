import Foundation

/// What started a capture. Holding Control at the moment of capture means
/// "copy to the clipboard only", except when Control belongs to the shortcut
/// that started the capture: then only a fresh Control press counts.
enum CaptureTrigger: Equatable {
    case menu
    case shortcut(includesControl: Bool)
    /// A capture shortcut pressed with Control added to it (⌃⇧⌘4 for ⇧⌘4,
    /// as on macOS): copy-only, whatever Control does afterwards.
    case copyShortcut

    /// Whether the capture is copy-only. `controlDown` is the Control state
    /// at the moment of capture; `pressedAfterOverlay` is whether that press
    /// began after the selection overlay appeared (always false for
    /// captures without an overlay).
    func isCopyOnly(controlDown: Bool, pressedAfterOverlay: Bool) -> Bool {
        switch self {
        case .copyShortcut: return true
        case .menu, .shortcut(includesControl: false): return controlDown
        case .shortcut(includesControl: true): return controlDown && pressedAfterOverlay
        }
    }
}

/// Follows the Control key while the selection overlay is up, to tell a
/// press that began after the overlay appeared from the shortcut's own
/// Control still being held.
struct ControlPressTracker {
    private var isDown: Bool
    /// True while Control is held by a press that began after `init`.
    private(set) var isFreshPress = false

    init(controlDownAtStart: Bool) {
        isDown = controlDownAtStart
    }

    mutating func update(controlDown: Bool) {
        if controlDown && !isDown { isFreshPress = true }
        if !controlDown { isFreshPress = false }
        isDown = controlDown
    }
}
