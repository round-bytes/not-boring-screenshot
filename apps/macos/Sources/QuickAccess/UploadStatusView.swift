import AppKit
import QuartzCore

/// The small round cancel at the end of an upload's bar: a disc dimmer and
/// smaller than a card's corner buttons, in the middle of a corner button's
/// area, all of which takes the click. Only the first click of a multiple
/// click presses it. Its colours are fixed, as the card's buttons' are.
final class UploadCancelButton: FirstMouseButton {
    init(target: AnyObject?, action: Selector) {
        super.init(frame: .zero)
        self.target = target
        self.action = action
        isBordered = false
        title = ""
        image = Icon.image(.close, String(localized: .cardCancelUpload), for: .uploadCancel)
        imagePosition = .imageOnly
        imageScaling = .scaleNone
        contentTintColor = CardButton.ink
        toolTip = String(localized: .cardCancelUpload)
        setAccessibilityLabel(String(localized: .cardCancelUpload))
        appearance = NSAppearance(named: .aqua)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// The disc, centred in the button.
    var discFrame: CGRect {
        let side = OverlayLayout.uploadCancelSize
        return CGRect(x: bounds.midX - side / 2, y: bounds.midY - side / 2, width: side, height: side)
    }

    override func draw(_ dirtyRect: NSRect) {
        (isHighlighted ? OverlayLayout.uploadCancelPressedFill : OverlayLayout.uploadCancelFill).setFill()
        NSBezierPath(ovalIn: discFrame).fill()
        super.draw(dirtyRect)
    }

    override func mouseDown(with event: NSEvent) {
        // The first click of the double click pressed it already.
        guard event.clickCount <= 1 else { return }
        super.mouseDown(with: event)
    }
}

/// What a card shows while its capture uploads, and for a while once the
/// upload has ended: the words in the middle (a check mark over "Link
/// copied"), and while it uploads, a bar along the bottom with a cancel at its
/// end. All of it sits on a blurred, darkened copy of the capture, so it reads
/// over a white capture and a black one alike. Only the cancel takes clicks:
/// the rest goes to the card.
@MainActor
final class UploadStatusView: NSView {
    enum Look { case uploading, outcome }
    /// nil once it is going away.
    private(set) var look: Look?
    /// The cancel was pressed.
    var onCancel: (() -> Void)?

    private let blurred = NonHittableView()
    private let dim = NonHittableView()
    private let bar = NonHittableView()
    private let track = CAShapeLayer()
    private let fill = CAShapeLayer()
    private let stack = NSStackView()
    private let glyph = NonHittableImageView()
    private let words = NSTextField(wrappingLabelWithString: "")
    private(set) lazy var cancelButton = UploadCancelButton(target: self, action: #selector(cancelClicked))
    /// Where the bar runs, its line included.
    private(set) var barFrame: CGRect = .zero

    override init(frame: CGRect) {
        super.init(frame: frame)
        wantsLayer = true
        for view in [blurred, dim, bar] {
            view.frame = bounds
            view.autoresizingMask = [.width, .height]
            view.wantsLayer = true
            addSubview(view)
        }
        blurred.layer?.contentsGravity = .resizeAspectFill
        blurred.layer?.backgroundColor = OverlayLayout.statusBackdropFill.cgColor
        dim.layer?.backgroundColor = OverlayLayout.statusBackdropDim.cgColor

        track.fillColor = OverlayLayout.uploadBarTrack.cgColor
        track.strokeColor = OverlayLayout.uploadBarTrackEdge.cgColor
        track.lineWidth = OverlayLayout.uploadBarTrackEdgeWidth
        fill.fillColor = nil
        fill.strokeColor = Brand.accent.cgColor
        fill.lineWidth = OverlayLayout.uploadBarLineWidth
        fill.lineCap = .round
        fill.strokeEnd = 0
        bar.layer?.addSublayer(track)
        bar.layer?.addSublayer(fill)

        words.font = Typography.uploadStatus
        words.textColor = OverlayLayout.cardInk
        words.alignment = .center
        words.maximumNumberOfLines = OverlayLayout.statusMaxLines
        words.lineBreakMode = .byWordWrapping
        words.cell?.truncatesLastVisibleLine = true
        words.isSelectable = false
        words.translatesAutoresizingMaskIntoConstraints = false
        glyph.image = Icon.image(.done, String(localized: .noticeLinkCopied), for: .cardStatus)
        glyph.contentTintColor = OverlayLayout.cardInk
        stack.setViews([glyph, words], in: .center)
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = OverlayLayout.statusGlyphGap
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        addSubview(cancelButton)
        let inset = OverlayLayout.statusTextInset
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            words.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, constant: -2 * inset),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// The blurred copy of the capture the card keeps for its own fill.
    func setBackdrop(_ image: CGImage?) {
        blurred.layer?.contents = image
    }

    /// Shows `look` with `text`, and the check mark over the words when
    /// `showsGlyph`. A bar starts empty.
    func show(_ look: Look, text: String, showsGlyph: Bool) {
        if look == .uploading && self.look != .uploading {
            // From nothing, at once: a move of the last bar does not carry on.
            fill.removeAnimation(forKey: "strokeEnd")
            setProgress(0, animated: false)
        }
        self.look = look
        words.stringValue = text
        glyph.isHidden = !showsGlyph
        bar.isHidden = look != .uploading
        cancelButton.isHidden = look != .uploading
    }

    /// Going away: nothing takes a click any more, while what it shows stays
    /// for the fade.
    func end() {
        look = nil
    }

    var text: String { words.stringValue }
    var font: NSFont? { words.font }
    var showsGlyph: Bool { !glyph.isHidden }
    var progress: Double { Double(fill.strokeEnd) }
    /// The bar's coloured part is moving on.
    var isBarMoving: Bool { fill.animationKeys()?.contains("strokeEnd") == true }
    var textFrame: CGRect { words.convert(words.bounds, to: self) }
    /// The check mark as it is laid out: without the room its symbol keeps
    /// under its baseline.
    var glyphFrame: CGRect { convert(glyph.alignmentRect(forFrame: glyph.frame), from: stack) }

    /// The bar's coloured part. Animated, it moves on from where it is drawn
    /// now, so quick reports do not make it jump back.
    func setProgress(_ fraction: Double, animated: Bool) {
        let from = fill.presentation()?.strokeEnd ?? fill.strokeEnd
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fill.strokeEnd = CGFloat(min(max(fraction, 0), 1))
        CATransaction.commit()
        if animated && from != fill.strokeEnd {
            Motion.animate(fill, from: ["strokeEnd": from])
        }
    }

    override func layout() {
        words.preferredMaxLayoutWidth = max(bounds.width - 2 * OverlayLayout.statusTextInset, 0)
        super.layout()
        // Where a corner button would sit, in the bottom-right corner.
        let side = ThumbnailView.cornerButtonSize
        cancelButton.frame = CGRect(x: bounds.width - ThumbnailView.cornerInset - side, y: ThumbnailView.cornerInset, width: side, height: side)
        layOutBar()
    }

    /// From the card's leading inset to just short of the cancel's disc,
    /// level with its middle.
    private func layOutBar() {
        let line = OverlayLayout.uploadBarLineWidth
        let midY = ThumbnailView.cornerInset + ThumbnailView.cornerButtonSize / 2
        let discMinX = bounds.width - ThumbnailView.cornerInset - (ThumbnailView.cornerButtonSize + OverlayLayout.uploadCancelSize) / 2
        let start = OverlayLayout.uploadBarInset, end = discMinX - OverlayLayout.uploadBarGap
        barFrame = CGRect(x: start, y: midY - line / 2, width: max(end - start, line), height: line)
        // The fill's round caps reach half the line past each end of its path.
        let path = CGMutablePath()
        path.move(to: CGPoint(x: barFrame.minX + line / 2, y: midY))
        path.addLine(to: CGPoint(x: barFrame.maxX - line / 2, y: midY))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        track.path = CGPath(roundedRect: barFrame, cornerWidth: line / 2, cornerHeight: line / 2, transform: nil)
        fill.path = path
        CATransaction.commit()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard look == .uploading, !isHidden else { return nil }
        let hit = super.hitTest(point)
        return hit === cancelButton ? hit : nil
    }

    @objc private func cancelClicked() {
        MainActor.assumeIsolated { onCancel?() }
    }
}
