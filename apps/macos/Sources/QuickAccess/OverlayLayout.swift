import AppKit

/// Sizes and positions of the quick-access cards, and the look of what a
/// card shows over its capture (a GIF being made, an upload).
enum OverlayLayout {
    /// Every card is this size, whatever the capture's size or shape.
    static let cardSize = CGSize(width: 210, height: 150)
    /// The card's corner radius.
    static let cardCornerRadius = CornerRadius.floating

    /// The card size at an Overlay size step (`AppSettings.overlayScale`):
    /// every card is still one size, scaled as a whole.
    static func cardSize(scale: CGFloat) -> CGSize {
        CGSize(width: (cardSize.width * scale).rounded(), height: (cardSize.height * scale).rounded())
    }

    /// The display a card goes on: with Move to active screen, the display
    /// the pointer was on when the latest capture arrived; otherwise the
    /// display the capture came from.
    static func display(for capture: CGDirectDisplayID, activeDisplay: CGDirectDisplayID?,
                        moveToActiveScreen: Bool) -> CGDirectDisplayID {
        moveToActiveScreen ? (activeDisplay ?? capture) : capture
    }

    /// From the sides and the foot of the cards' `area`, and between cards.
    static let margin: CGFloat = 40, spacing: CGFloat = 10

    // MARK: Edge and shadow

    /// The thin light line around a card.
    static let cardEdge = NSColor(white: CardBackdrop.hoverGrey, alpha: 0.44)
    static let cardEdgeWidth: CGFloat = 1
    /// The outline of the newest card while there are others: this far to
    /// each side of the card's edge.
    static let outlineReach: CGFloat = 2
    static let outlineOpacity: Float = 0.7

    /// Makes `layer` the outline of `card`, not showing yet. It gets thinner
    /// from the inside as it goes, so its frame is where it starts.
    static func setOutline(_ layer: CALayer, around card: CGRect) {
        layer.frame = card.insetBy(dx: -outlineReach, dy: -outlineReach)
        layer.cornerRadius = cardCornerRadius + outlineReach
        layer.cornerCurve = .continuous
        layer.borderColor = NSColor.controlAccentColor.cgColor
        layer.borderWidth = 0
        layer.opacity = 0
    }
    /// The soft shadow around a card, longer below it.
    static let shadowOpacity: Float = 0.6
    static let shadowRadius: CGFloat = 20
    static let shadowDrop: CGFloat = 14
    /// How far the shadow can still be seen from the card.
    static let shadowReach: CGFloat = 80

    /// How much of a closed card can still be seen as it leaves the screen;
    /// what lies around it has gone by then.
    static let leavingOpacity: CGFloat = 0.3

    // MARK: Placement

    /// How far from its place, toward its side of the screen, a new card
    /// starts.
    private static let arrivingDistance: CGFloat = 60

    static func arrivingFrame(to frame: CGRect, side: OverlaySide) -> CGRect {
        frame.offsetBy(dx: side == .left ? -arrivingDistance : arrivingDistance, dy: 0)
    }


    /// Where a capture sits in a card: it covers the card, centred, and what
    /// is over the edges is cut off.
    static func imageFrame(for pointSize: CGSize, in card: CGSize = cardSize) -> CGRect {
        let w = pointSize.width, h = pointSize.height
        guard w > 0, h > 0, card.width > 0, card.height > 0 else { return .zero }
        // Compare the two ratios without dividing, and compute the free side
        // as a product over a quotient so round values stay exact.
        let size = w * card.height >= h * card.width ? CGSize(width: w * card.height / h, height: card.height)
            : CGSize(width: card.width, height: h * card.width / w)
        return CGRect(x: (card.width - size.width) / 2, y: (card.height - size.height) / 2, width: size.width, height: size.height)
    }

    /// How large a card shows a capture, 1 being its real size.
    static func zoom(for pointSize: CGSize, in card: CGSize = cardSize) -> CGFloat {
        pointSize.width > 0 ? imageFrame(for: pointSize, in: card).width / pointSize.width : 1
    }

    /// A capture that goes this many times over the card's side is cut to
    /// what shows of it, so a card never keeps all of a very long one.
    private static let mostOverflow: CGFloat = 3

    /// The part of a capture a card keeps, in the capture's points: all of
    /// it, or the middle of one that is very long.
    static func keptPart(of pointSize: CGSize, in card: CGSize = cardSize) -> CGRect {
        let whole = CGRect(origin: .zero, size: pointSize), frame = imageFrame(for: pointSize, in: card)
        guard frame.width > card.width * mostOverflow || frame.height > card.height * mostOverflow else { return whole }
        let zoom = zoom(for: pointSize, in: card)
        let size = CGSize(width: min(pointSize.width, card.width / zoom), height: min(pointSize.height, card.height / zoom))
        return CGRect(x: (pointSize.width - size.width) / 2, y: (pointSize.height - size.height) / 2, width: size.width, height: size.height)
    }

    /// The part of `screen` the cards stand in: clear of the menu bar and the
    /// Dock, and where the Dock is hidden, of the place it comes up in.
    static func area(screenFrame: CGRect, visibleFrame: CGRect) -> CGRect {
        let bottom = min(max(visibleFrame.minY, screenFrame.minY + dockRoom), visibleFrame.maxY)
        return CGRect(x: visibleFrame.minX, y: bottom, width: visibleFrame.width, height: visibleFrame.maxY - bottom)
    }

    @MainActor
    static func area(of screen: NSScreen) -> CGRect { area(screenFrame: screen.frame, visibleFrame: screen.visibleFrame) }

    /// Kept free at the foot of a screen that shows no Dock there.
    static let dockRoom: CGFloat = 60

    /// Frames in global AppKit points for `count` cards, oldest first: index
    /// 0 is the bottom frame at the screen corner, newer ones stack upward.
    static func frames(count: Int, cardSize: CGSize = cardSize, visibleFrame: CGRect, side: OverlaySide) -> [CGRect] {
        let x: CGFloat
        switch side {
        case .left: x = visibleFrame.minX + margin
        case .right: x = visibleFrame.maxX - margin - cardSize.width
        }
        return (0..<max(count, 0)).map { index in
            CGRect(x: x, y: visibleFrame.minY + margin + CGFloat(index) * (cardSize.height + spacing),
                   width: cardSize.width, height: cardSize.height)
        }
    }

    /// Between the top card and the tip over it.
    static let tipGap: CGFloat = 26

    /// Over the top card, in its column; nil when there is no room.
    static func tipFrame(size: CGSize, over card: CGRect, visibleFrame: CGRect, side: OverlaySide) -> CGRect? {
        let frame = CGRect(x: side == .left ? card.minX : card.maxX - size.width, y: card.maxY + tipGap, width: size.width, height: size.height)
        return frame.maxY <= visibleFrame.maxY - spacing ? frame : nil
    }

    /// A small panel level with a card's foot, on the side of it that faces
    /// the screen's middle; where the first card goes when there is none.
    /// Always wholly on the screen.
    static func promptFrame(size: CGSize, beside card: CGRect?, visibleFrame: CGRect, side: OverlaySide) -> CGRect {
        var origin = CGPoint(x: side == .left ? visibleFrame.minX + margin : visibleFrame.maxX - margin - size.width,
                             y: visibleFrame.minY + margin)
        if let card { origin = CGPoint(x: side == .left ? card.maxX + spacing : card.minX - spacing - size.width, y: card.minY) }
        return CGRect(x: max(min(origin.x, visibleFrame.maxX - margin - size.width), visibleFrame.minX + margin),
                      y: max(min(origin.y, visibleFrame.maxY - margin - size.height), visibleFrame.minY + margin),
                      width: size.width, height: size.height)
    }

    /// How much of the screen's height or width a preview takes at most.
    static let previewShare: CGFloat = 0.7

    /// A card's preview: as large as fits, never past the capture's own
    /// pixels, level with the card on the side facing the screen's middle.
    static func previewFrame(pointSize: CGSize, pixelSize: CGSize, beside card: CGRect, visibleFrame: CGRect, side: OverlaySide) -> CGRect {
        guard pointSize.width > 0, pointSize.height > 0 else { return CGRect(origin: card.origin, size: .zero) }
        let zoom = min(visibleFrame.width * previewShare / pointSize.width, visibleFrame.height * previewShare / pointSize.height,
                       max(pixelSize.width / pointSize.width, 1))
        let size = CGSize(width: (pointSize.width * zoom).rounded(), height: (pointSize.height * zoom).rounded())
        let x = side == .left ? card.maxX + spacing : card.minX - spacing - size.width
        let y = card.midY - size.height / 2
        return CGRect(x: max(min(x, visibleFrame.maxX - spacing - size.width), visibleFrame.minX + spacing),
                      y: max(min(y, visibleFrame.maxY - spacing - size.height), visibleFrame.minY + spacing),
                      width: size.width, height: size.height)
    }

    // MARK: Status

    /// The line of the ring in the middle of a card whose GIF is being made.
    static let progressLineWidth: CGFloat = 4
    /// The line of an upload's bar: thinner than the ring, as it runs along
    /// the card's edge rather than in its middle.
    static let uploadBarLineWidth: CGFloat = 3
    /// The ring in the middle of a card whose GIF is being made.
    static let progressRingRadius: CGFloat = 17
    /// Under the coloured part of the ring.
    static let progressTrack = NSColor.white.withAlphaComponent(0.3)
    /// White words and glyphs over a card's dark fills: an upload's status,
    /// and a recording's badge.
    static let cardInk = NSColor.white
    /// The band along the foot of a recording's card, and the less important
    /// words on it.
    static let footerFill = NSColor.black.withAlphaComponent(0.5)
    static let cardSecondaryInk = NSColor.white.withAlphaComponent(0.75)
    /// Under the blurred copy of the capture an upload's status sits on, and
    /// all there is without one: nothing of the card shows through.
    static let statusBackdropFill = NSColor.black
    /// Over the blurred copy of the capture an upload's status sits on: dark
    /// enough that the words read over a white capture (at least 4.5:1).
    static let statusBackdropDim = NSColor.black.withAlphaComponent(0.6)
    /// Under the coloured part of the upload bar: darker than the backdrop over
    /// a light capture, and set off from a black one by its edge.
    static let uploadBarTrack = NSColor.black.withAlphaComponent(0.35)
    static let uploadBarTrackEdge = NSColor.white.withAlphaComponent(0.3)
    static let uploadBarTrackEdgeWidth: CGFloat = 1
    /// From the card's leading edge to the upload bar.
    static let uploadBarInset: CGFloat = 14
    /// From the upload bar's end to the cancel button's disc.
    static let uploadBarGap: CGFloat = 8
    /// The upload's cancel: a small disc, smaller than the corner buttons and
    /// dimmer than the status's words, with the buttons' dark cross
    /// (`CardButton.ink`). It takes clicks over a corner button's area,
    /// centred on the disc.
    static let uploadCancelSize: CGFloat = 14
    static let uploadCancelFill = NSColor.white.withAlphaComponent(0.5)
    static let uploadCancelPressedFill = NSColor.white.withAlphaComponent(0.35)
    /// Between the check mark and "Link copied" under it.
    static let statusGlyphGap: CGFloat = 8
    /// From the card's sides to a status's words.
    static let statusTextInset: CGFloat = 16
    /// A failure message wraps to this many lines at most.
    static let statusMaxLines = 2
    /// How long "Link copied" or a failure shows before it fades.
    static let statusShowTime: TimeInterval = 3

    /// Where a retired thumbnail slides to: off its frame toward the side
    /// the stack sits on.
    static func retiredFrame(from frame: CGRect, side: OverlaySide) -> CGRect {
        let distance = frame.width + margin
        return frame.offsetBy(dx: side == .left ? -distance : distance, dy: 0)
    }
}
