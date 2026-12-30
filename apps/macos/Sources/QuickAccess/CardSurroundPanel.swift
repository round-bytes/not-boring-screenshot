import SwiftUI

/// What lies around a quick-access card: its soft shadow, wider than the
/// system draws one, and the outline of the newest card. A window of its own,
/// so that the card's window is the card alone, and clicks beside the card go
/// to what is there.
final class CardSurroundPanel: NSPanel {
    /// The outer half of the outline; the card draws the inner one.
    let outline = CALayer()

    static func frame(around card: CGRect) -> CGRect {
        card.insetBy(dx: -OverlayLayout.shadowReach, dy: -OverlayLayout.shadowReach)
    }

    init(around card: CGRect) {
        let frame = Self.frame(around: card)
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        ignoresMouseEvents = true
        animationBehavior = .none

        let view = NSView(frame: CGRect(origin: .zero, size: frame.size))
        view.wantsLayer = true
        let inside = CGRect(origin: CGPoint(x: OverlayLayout.shadowReach, y: OverlayLayout.shadowReach), size: card.size)
        let shadow = CALayer(), radius = OverlayLayout.cardCornerRadius
        shadow.frame = view.bounds
        shadow.shadowPath = CGPath(roundedRect: inside, cornerWidth: radius, cornerHeight: radius, transform: nil)
        shadow.shadowColor = NSColor.black.cgColor
        shadow.shadowOpacity = OverlayLayout.shadowOpacity
        shadow.shadowRadius = OverlayLayout.shadowRadius
        shadow.shadowOffset = CGSize(width: 0, height: -OverlayLayout.shadowDrop)
        view.layer?.addSublayer(shadow)

        OverlayLayout.setOutline(outline, around: inside)
        view.layer?.addSublayer(outline)
        // Not under the card, where it would show while the card fades.
        let hole = Path(roundedRect: inside.insetBy(dx: 0.5, dy: 0.5), cornerRadius: radius, style: .continuous)
        let around = CGMutablePath()
        around.addRect(view.bounds)
        around.addPath(hole.cgPath)
        let mask = CAShapeLayer()
        mask.path = around
        mask.fillRule = .evenOdd
        view.layer?.mask = mask
        contentView = view
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}
