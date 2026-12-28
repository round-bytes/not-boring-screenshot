import CoreGraphics

/// What a two-finger swipe on a card means. `travel` is how far the fingers
/// went: x to the right, y downwards.
enum CardSwipe {
    enum Outcome: Equatable {
        /// Toward the screen's edge: the card leaves, and Restore Recently
        /// Closed brings it back. A swipe never deletes.
        case close
        /// Downwards: every card out of sight until shown again.
        case hide
        case stay
    }

    static let threshold: CGFloat = 60

    /// How far the card follows the fingers: only toward its edge.
    static func offset(for travel: CGVector, side: OverlaySide) -> CGFloat {
        guard abs(travel.dx) > abs(travel.dy) else { return 0 }
        return side == .left ? min(travel.dx, 0) : max(travel.dx, 0)
    }

    static func outcome(for travel: CGVector, side: OverlaySide) -> Outcome {
        if abs(offset(for: travel, side: side)) >= threshold { return .close }
        return travel.dy >= threshold && travel.dy > abs(travel.dx) ? .hide : .stay
    }
}
