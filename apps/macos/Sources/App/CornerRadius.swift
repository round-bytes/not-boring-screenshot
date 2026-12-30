import CoreGraphics

/// The corner radii of the app's floating pieces, in one place, so a
/// quick-access card and a pinned image are rounded alike.
enum CornerRadius {
    /// A quick-access card and a pinned image.
    static let floating: CGFloat = 18

    /// The panels over the screen: All-In-One, the record bar, a recording's controls.
    static let panel: CGFloat = 14

    /// A field sunk into a floating panel (the selection's width and height).
    static let well: CGFloat = 5

    /// The radius for a floating piece of `size`: `floating`, and less only
    /// on a piece too small to carry it (never more than a quarter of its
    /// shorter side, so a tiny pin does not turn into a lozenge).
    static func floating(for size: CGSize) -> CGFloat {
        min(floating, (min(size.width, size.height) / 4).rounded(.down))
    }
}
