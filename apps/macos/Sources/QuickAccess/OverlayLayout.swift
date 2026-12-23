import CoreGraphics

/// Sizes and positions of the quick-access cards.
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

    /// Where a retired thumbnail slides to: off its frame toward the side
    /// the stack sits on.
    static func retiredFrame(from frame: CGRect, side: OverlaySide) -> CGRect {
        let distance = frame.width + margin
        return frame.offsetBy(dx: side == .left ? -distance : distance, dy: 0)
    }
}
