import AppKit

/// Sizes and positions of the quick-access cards, and the look of what a
/// card shows over its capture (a GIF being made, an upload).
enum OverlayLayout {
    /// Every card is this size, whatever the capture's size or shape.
    static let cardSize = CGSize(width: 240, height: 150)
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

    static let margin: CGFloat = 20, spacing: CGFloat = 12

    /// Where a capture sits inside a card: whole, centred, and never larger
    /// than its real size.
    static func imageFrame(for pointSize: CGSize, in card: CGSize = cardSize) -> CGRect {
        let w = pointSize.width, h = pointSize.height
        guard w > 0, h > 0, card.width > 0, card.height > 0 else { return .zero }
        var size = pointSize
        if w > card.width || h > card.height {
            // Compare the two ratios without dividing, and compute the free
            // side as a product over a quotient so round values stay exact.
            if w * card.height >= h * card.width {
                size = CGSize(width: card.width, height: h * card.width / w)
            } else {
                size = CGSize(width: w * card.height / h, height: card.height)
            }
        }
        return CGRect(x: (card.width - size.width) / 2, y: (card.height - size.height) / 2, width: size.width, height: size.height)
    }

    /// Fitted whole, a capture whose short side would be under this many
    /// points shows nothing one could make out.
    private static let leastShortSide: CGFloat = 20
    /// How many points it gets instead.
    private static let shortSide: CGFloat = 96

    /// The part of a capture a card shows: all of it, or, when it is very
    /// long, as much as fits of its start (the top, or the leading edge).
    static func visiblePart(of pointSize: CGSize, in card: CGSize = cardSize) -> CGSize {
        let whole = imageFrame(for: pointSize, in: card).size, short = min(pointSize.width, pointSize.height)
        guard short > 0, whole != pointSize, min(whole.width, whole.height) < leastShortSide else { return pointSize }
        let isTall = pointSize.height > pointSize.width
        // Never above its real size, nor over the card's edges.
        let zoom = min(1, shortSide / short, (isTall ? card.width : card.height) / short)
        return isTall ? CGSize(width: pointSize.width, height: min(pointSize.height, card.height / zoom))
            : CGSize(width: min(pointSize.width, card.width / zoom), height: pointSize.height)
    }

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
