import AppKit
import SwiftUI

/// How things move. Every animation in the app takes its duration and curve
/// from here: 400 ms, ease-out. Views never set a duration of their own.
enum Motion {
    /// 0.4 s.
    static let duration: TimeInterval = 0.4
    /// Fast at first, settling at the end.
    static var timing: CAMediaTimingFunction { CAMediaTimingFunction(name: .easeOut) }
    /// The same motion for SwiftUI.
    static let swiftUI = Animation.easeOut(duration: duration)

    /// The duration to use now: zero when the user asked the system to
    /// reduce motion, so changes still happen but nothing travels.
    static var currentDuration: TimeInterval {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : duration
    }

    /// The key of the fade `fadeNextDrawing(of:)` adds (Core Animation
    /// keeps every transition under this one key).
    static let fadeKey = kCATransition

    /// Makes `view`'s next drawing fade in over what it shows now, with the
    /// app's motion: for a change of a control's fill or ink. The view's
    /// state, and so anything drawn from it, is the new look at once; only
    /// the screen shows the fade. Nothing fades while the view is not in a
    /// window on screen, is hidden, or has not been drawn yet.
    @MainActor
    static func fadeNextDrawing(of view: NSView) {
        let duration = currentDuration
        guard duration > 0, view.window?.isVisible == true, !view.isHiddenOrHasHiddenAncestor,
              let layer = view.layer, layer.contents != nil else { return }
        let fade = CATransition()
        fade.type = .fade
        fade.duration = duration
        fade.timingFunction = timing
        layer.add(fade, forKey: fadeKey)
    }

    /// `layer` goes from `start` to what it is now, with the app's motion:
    /// a key path of the layer and its first value for each change.
    @MainActor
    static func animate(_ layer: CALayer, from start: [String: Any]) {
        for (keyPath, value) in start {
            let change = CABasicAnimation(keyPath: keyPath)
            change.fromValue = value
            change.duration = currentDuration
            change.timingFunction = timing
            layer.add(change, forKey: keyPath)
        }
    }

    /// Runs `changes` (made through `animator()`) with the app's motion.
    @MainActor
    static func animate(_ changes: () -> Void, completion: (() -> Void)? = nil) {
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = currentDuration
            context.timingFunction = timing
            changes()
        }, completionHandler: completion)
    }
}
