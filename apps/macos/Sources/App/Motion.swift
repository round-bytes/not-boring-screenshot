import AppKit
import SwiftUI

/// How things move. Every animation in the app takes its duration and curve
/// from here: 400 ms, ease-out, unless a `Pace` below is named. Views never
/// set a duration of their own.
enum Motion {
    /// How long a change takes, and how its speed changes on the way.
    struct Pace: Equatable {
        let duration: TimeInterval
        /// The two control points of its curve: x1, y1, x2, y2.
        let curve: [Float]

        var timing: CAMediaTimingFunction { CAMediaTimingFunction(controlPoints: curve[0], curve[1], curve[2], curve[3]) }
        /// Zero when the user asked the system to reduce motion.
        var currentDuration: TimeInterval { Motion.reducesMotion ? 0 : duration }

        /// The app's usual motion: `Motion.duration`, ease-out.
        static let standard = Pace(duration: Motion.duration, curve: [0, 0, 0.58, 1])
        /// A card's buttons come and go with the pointer.
        static let hover = Pace(duration: 0.2, curve: [0.215, 0.61, 0.355, 1])
        /// A new card comes the last bit of its way: past its place, and back
        /// (`WindowSlide`).
        static let arrive = Pace(duration: 0.26, curve: [0.32, 0.83, 0.39, 1.31])
        /// The other cards slide to their new places: a little past them, and
        /// back.
        static let settle = Pace(duration: 0.3, curve: [0.67, 1.26, 0.58, 1.02])
        /// A new card fades in on its way there.
        static let arriveFade = Pace(duration: 0.28, curve: [0, 0, 1, 1])
        /// A closed card slides off the side of the screen.
        static let leave = Pace(duration: 0.43, curve: [0.46, 0, 0.96, 1])
        /// It fades meanwhile.
        static let leaveFade = Pace(duration: 0.43, curve: [0, 0, 1, 1])
        /// The outline of the newest card goes by itself.
        static let newestOutline = Pace(duration: 5.4, curve: [0.42, 0, 0.58, 1])
    }

    /// 0.4 s.
    static let duration: TimeInterval = 0.4
    /// Fast at first, settling at the end.
    static var timing: CAMediaTimingFunction { CAMediaTimingFunction(name: .easeOut) }
    /// The same motion for SwiftUI.
    static let swiftUI = Animation.easeOut(duration: duration)

    /// The duration to use now: zero when the user asked the system to
    /// reduce motion, so changes still happen but nothing travels.
    static var currentDuration: TimeInterval { reducesMotion ? 0 : duration }

    static var reducesMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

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
        guard currentDuration > 0, view.window?.isVisible == true, !view.isHiddenOrHasHiddenAncestor,
              let layer = view.layer, layer.contents != nil else { return }
        crossfade(layer)
    }

    /// What `layer` shows next fades in over what it shows now, at `pace`.
    @MainActor
    static func crossfade(_ layer: CALayer, at pace: Pace = .standard) {
        let fade = CATransition()
        fade.type = .fade
        fade.duration = pace.currentDuration
        fade.timingFunction = pace.timing
        layer.add(fade, forKey: fadeKey)
    }

    /// `layer` goes from `start` to what it is now, at `pace`: a key path of
    /// the layer and its first value for each change.
    @MainActor
    static func animate(_ layer: CALayer, at pace: Pace = .standard, from start: [String: Any]) {
        for (keyPath, value) in start {
            let change = CABasicAnimation(keyPath: keyPath)
            change.fromValue = value
            change.duration = pace.currentDuration
            change.timingFunction = pace.timing
            layer.add(change, forKey: keyPath)
        }
    }

    /// Runs `changes` (made through `animator()`) at `pace`.
    @MainActor
    static func animate(at pace: Pace = .standard, _ changes: () -> Void, completion: (() -> Void)? = nil) {
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = pace.currentDuration
            context.timingFunction = pace.timing
            changes()
        }, completionHandler: completion)
    }
}
