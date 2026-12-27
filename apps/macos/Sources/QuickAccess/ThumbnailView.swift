import AppKit
import QuartzCore

/// What a thumbnail asks its controller to do.
@MainActor
protocol ThumbnailViewDelegate: AnyObject {
    func thumbnailCopy(_ id: UUID)
    func thumbnailSave(_ id: UUID)
    func thumbnailClose(_ id: UUID)
    func thumbnailPin(_ id: UUID)
    func thumbnailAnnotate(_ id: UUID)
    /// A video's card only.
    func thumbnailTrim(_ id: UUID)
    /// Double-click on a recording: open it in its app.
    func thumbnailOpen(_ id: UUID)
    func thumbnailUpload(_ id: UUID)
    /// Cancel, while its GIF is being made.
    func thumbnailCancel(_ id: UUID)
    /// Cancel, while it is being uploaded.
    func thumbnailCancelUpload(_ id: UUID)
    func thumbnailMenu(_ id: UUID) -> NSMenu
    func thumbnailHoverChanged(_ id: UUID, isInside: Bool)
    /// A copy of the file with its user-facing name, for dragging out.
    func thumbnailDragFileURL(_ id: UUID) -> URL?
    func thumbnailDragEnded(_ id: UUID, operation: NSDragOperation)
    /// Esc after a click: close the thumbnail (Restore Recently Closed
    /// brings it back) and give the keyboard back to the app that had it.
    func thumbnailEscape(_ id: UUID)
}

/// A button that works on the first click in a non-key panel.
class FirstMouseButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// A button on a card's hover scrim: a solid light shape with dark content.
/// Its colours are fixed, so it reads the same over any capture and in
/// light or dark appearance. The fill is opaque: a material or a see-through
/// fill would take on what lies under it.
final class CardButton: FirstMouseButton {
    enum Shape { case capsule, circle }
    static let fill = NSColor(white: 1, alpha: 1)
    static let pressedFill = NSColor(white: 0.82, alpha: 1)
    static let ink = NSColor(white: 0.08, alpha: 1)

    private let shape: Shape

    /// A text capsule. `toolTip` says what the title cannot (its shortcut).
    init(title: String, toolTip: String? = nil, target: AnyObject?, action: Selector) {
        shape = .capsule
        super.init(frame: .zero)
        setUp(target: target, action: action)
        attributedTitle = NSAttributedString(string: title, attributes: [
            .font: Typography.card, .foregroundColor: Self.ink,
        ])
        self.toolTip = toolTip
    }

    /// A round glyph button. A glyph alone always has a tooltip: `toolTip`,
    /// or its `label`.
    init(image: NSImage?, label: String, toolTip: String? = nil, target: AnyObject?, action: Selector) {
        shape = .circle
        super.init(frame: .zero)
        setUp(target: target, action: action)
        title = ""
        self.image = image
        imagePosition = .imageOnly
        imageScaling = .scaleNone
        contentTintColor = Self.ink
        self.toolTip = toolTip ?? label
        setAccessibilityLabel(label)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private func setUp(target: AnyObject?, action: Selector) {
        self.target = target
        self.action = action
        isBordered = false
        wantsLayer = true
        layer?.backgroundColor = Self.fill.cgColor
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = 0.18
        layer?.shadowRadius = 3
        layer?.shadowOffset = CGSize(width: 0, height: -1)
        layer?.masksToBounds = false
        // Fixed colours: never restyled by the window's appearance.
        appearance = NSAppearance(named: .aqua)
    }

    override func layout() {
        super.layout()
        layer?.cornerRadius = min(bounds.width, bounds.height) / 2
    }

    /// The frame is the shape: no hidden margins around it.
    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsetsZero }

    override func highlight(_ flag: Bool) {
        layer?.backgroundColor = (flag ? Self.pressedFill : Self.fill).cgColor
    }
}

/// A container whose own area does not take clicks; its subviews still do.
final class PassThroughView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return hit === self ? nil : hit
    }
}

/// A display-only view: never takes clicks, nor do its subviews.
final class NonHittableView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// An image view that lets clicks through to the thumbnail for drag and click.
final class NonHittableImageView: NSImageView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// One quick-access card: the capture fitted inside a card of fixed size,
/// over a blurred copy of itself, with a hover scrim and actions.
final class ThumbnailView: NSView, NSDraggingSource {
    let captureID: UUID
    weak var delegate: ThumbnailViewDelegate?

    private let backdropView = NonHittableView()
    private let imageView = NonHittableImageView()
    /// Under the progress of a GIF being made, and under an upload's status.
    private let statusDim = NonHittableView()
    // Layered above the image: the scrim with its buttons, then the status,
    // which is display-only so it never covers the buttons, then the one
    // control an upload has.
    private let hoverLayer = PassThroughView()
    private let statusContainer = NonHittableView()
    private let progressTrack = CAShapeLayer()
    private let progressRing = CAShapeLayer()
    private let barTrack = CAShapeLayer()
    private let barFill = CAShapeLayer()
    /// The check mark over the words, centred.
    private let statusStack = NSStackView()
    private let statusGlyph = NonHittableImageView()
    private let statusLabel = NSTextField(wrappingLabelWithString: "")
    private let statusControls = PassThroughView()
    private var cancelUploadButton: NSButton?
    private let centerStack = NSStackView()
    private var centerButtons: [NSButton] = []
    private var cancelButton: NSButton?
    private var cornerButtons: [NSButton] = []
    private var uploadButton: NSButton?
    /// On a recording's card, shown while that is a video.
    private var trimButton: NSButton?
    /// False while there is no upload backend: no upload button, no ⌘U.
    let showsUpload: Bool
    /// A recording can be neither annotated nor pinned, and shows its badge.
    private let isRecording: Bool
    private var media: (type: MediaType, duration: TimeInterval?)
    private var badgeView: MediaBadgeView?
    /// Its GIF is being made: all there is to do is to call that off.
    private(set) var isMaking = false
    private var mouseDownEvent: NSEvent?
    private var isHovering = false

    /// What an upload shows: under way (the words, the bar and cancel), or
    /// over (the words alone, for a while).
    private enum UploadLook { case uploading, outcome }
    private var uploadLook: UploadLook?
    /// Bumped by every status, so an end or a fade meant for an older one
    /// does nothing.
    private var statusNumber = 0
    private var cancelStatusEnd: (() -> Void)?
    /// Runs `work` after a delay and returns a cancel: how "Link copied" or a
    /// failure ends. Tests replace it.
    var scheduleStatusEnd: (TimeInterval, @escaping @MainActor () -> Void) -> () -> Void = { delay, work in
        let item = DispatchWorkItem { MainActor.assumeIsolated { work() } }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
        return { item.cancel() }
    }

    @MainActor
    init(captureID: UUID, image: NSImage?, size: CGSize, showsUpload: Bool, media: MediaType = .image, duration: TimeInterval? = nil) {
        self.captureID = captureID
        self.showsUpload = showsUpload
        isRecording = media.isRecording
        self.media = (media, duration)
        super.init(frame: CGRect(origin: .zero, size: size))
        wantsLayer = true
        layer?.cornerRadius = OverlayLayout.cardCornerRadius
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.borderWidth = 1
        layer?.borderColor = NSColor.separatorColor.cgColor
        layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor

        backdropView.frame = bounds
        backdropView.autoresizingMask = [.width, .height]
        backdropView.wantsLayer = true
        backdropView.layer?.contentsGravity = .resizeAspectFill
        addSubview(backdropView)

        imageView.imageScaling = .scaleProportionallyUpOrDown
        // Lifts the capture off its blurred fill where the two meet.
        let lift = NSShadow()
        lift.shadowColor = NSColor.black.withAlphaComponent(0.35)
        lift.shadowBlurRadius = 6
        lift.shadowOffset = NSSize(width: 0, height: -1)
        imageView.wantsLayer = true
        imageView.shadow = lift
        addSubview(imageView)
        setImage(image)
        statusDim.frame = bounds
        statusDim.autoresizingMask = [.width, .height]
        statusDim.wantsLayer = true
        statusDim.layer?.backgroundColor = Self.dim
        statusDim.isHidden = true
        addSubview(statusDim)

        buildHoverLayer()
        buildStatus()
        showMedia()
        // VoiceOver reads what the card shows (`setStatus` sets its value).
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(isRecording ? "Recording" : "Screenshot")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var acceptsFirstResponder: Bool { true }

    /// `image.size` is in the capture's points, all of it or the part that is
    /// shown; its pixels may be a downsampled copy.
    func setImage(_ image: NSImage?) {
        imageView.image = image
        var backdrop: CGImage?
        if let cgImage = image?.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            backdrop = CardBackdrop.image(from: cgImage, card: bounds.size, scale: 2)
        }
        backdropView.layer?.contents = backdrop
        needsLayout = true
    }

    /// What kind of file the capture is now, and how long it plays.
    func setMedia(_ type: MediaType, duration: TimeInterval?) {
        media = (type, duration)
        showMedia()
    }

    private var isVideo: Bool { media.type == .video && !isMaking }

    @MainActor
    private func showMedia() {
        trimButton?.isHidden = !isVideo
        badgeView?.removeFromSuperview()
        badgeView = MediaBadge(media: isMaking ? .gif : media.type, duration: media.duration).map(MediaBadgeView.init)
        guard let badgeView else { return }
        badgeView.setFrameOrigin(CGPoint(x: MediaBadge.inset, y: MediaBadge.inset))
        // Where the upload bar runs.
        badgeView.isHidden = uploadLook != nil
        addSubview(badgeView, positioned: .below, relativeTo: hoverLayer)
    }

    /// The capture's frame inside the card.
    var imageFrame: CGRect { imageView.frame }

    override func layout() {
        super.layout()
        imageView.frame = OverlayLayout.imageFrame(for: imageView.image?.size ?? .zero, in: bounds.size)
        statusLabel.preferredMaxLayoutWidth = max(bounds.width - 2 * OverlayLayout.statusTextInset, 0)
        layOutUploadBar()
    }

    // MARK: Hover

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) {
        setHovering(true)
    }

    override func mouseExited(with event: NSEvent) {
        setHovering(false)
    }

    private func setHovering(_ hovering: Bool) {
        guard hovering != isHovering else { return }
        isHovering = hovering
        // The dim and every button sit in `hoverLayer`, so they move as one.
        Motion.animate { hoverLayer.animator().alphaValue = hovering ? 1 : 0 }
        MainActor.assumeIsolated { delegate?.thumbnailHoverChanged(captureID, isInside: hovering) }
    }

    private func buildHoverLayer() {
        hoverLayer.frame = bounds
        hoverLayer.autoresizingMask = [.width, .height]
        hoverLayer.wantsLayer = true
        hoverLayer.layer?.backgroundColor = Self.dim
        hoverLayer.alphaValue = 0
        addSubview(hoverLayer)

        let copy = textButton("Copy", "Copy (⌘C)", #selector(copyClicked))
        let save = textButton("Save", "Save (⌘S)", #selector(saveClicked))
        centerButtons = [copy, save]
        centerStack.setViews(centerButtons, in: .center)
        centerStack.orientation = .vertical
        centerStack.spacing = Self.centerSpacing
        centerStack.translatesAutoresizingMaskIntoConstraints = false
        hoverLayer.addSubview(centerStack)
        let cancel = textButton("Cancel", "Cancel the GIF", #selector(cancelClicked))
        cancel.isHidden = true
        cancel.translatesAutoresizingMaskIntoConstraints = false
        hoverLayer.addSubview(cancel)
        cancelButton = cancel
        NSLayoutConstraint.activate([
            centerStack.centerXAnchor.constraint(equalTo: hoverLayer.centerXAnchor),
            centerStack.centerYAnchor.constraint(equalTo: hoverLayer.centerYAnchor),
            // Under the ring.
            cancel.centerXAnchor.constraint(equalTo: hoverLayer.centerXAnchor),
            cancel.bottomAnchor.constraint(equalTo: hoverLayer.bottomAnchor, constant: -Self.cornerInset),
            cancel.widthAnchor.constraint(equalToConstant: Self.centerButtonSize.width),
            copy.widthAnchor.constraint(equalToConstant: Self.centerButtonSize.width),
            save.widthAnchor.constraint(equalToConstant: Self.centerButtonSize.width),
        ])

        let close = iconButton("xmark", "Close", "Close (⌘W)", #selector(closeClicked))
        cornerButtons = [close]
        if !isRecording {
            cornerButtons.append(iconButton("pin", "Pin", "Pin to the Screen", #selector(pinClicked)))
            cornerButtons.append(iconButton("pencil", "Annotate", "Annotate (⌘E)", #selector(annotateClicked)))
        } else {
            let trim = iconButton("scissors", "Trim", "Trim (⌘E)", #selector(trimClicked))
            trimButton = trim
            cornerButtons.append(trim)
        }
        if showsUpload {
            let upload = iconButton("icloud.and.arrow.up", "Upload", "Upload (⌘U)", #selector(uploadClicked))
            uploadButton = upload
            cornerButtons.append(upload)
        }
        let inset = Self.cornerInset
        for (button, corner) in zip(cornerButtons, [(false, true), (true, true), (false, false), (true, false)]) {
            button.translatesAutoresizingMaskIntoConstraints = false
            hoverLayer.addSubview(button)
            let (right, top) = corner
            NSLayoutConstraint.activate([
                button.widthAnchor.constraint(equalToConstant: Self.cornerButtonSize),
                button.heightAnchor.constraint(equalToConstant: Self.cornerButtonSize),
                right ? button.trailingAnchor.constraint(equalTo: hoverLayer.trailingAnchor, constant: -inset)
                      : button.leadingAnchor.constraint(equalTo: hoverLayer.leadingAnchor, constant: inset),
                top ? button.topAnchor.constraint(equalTo: hoverLayer.topAnchor, constant: inset)
                    : button.bottomAnchor.constraint(equalTo: hoverLayer.bottomAnchor, constant: -inset),
            ])
        }
    }

    /// Strong enough that light buttons read over any capture.
    private static let dim = NSColor.black.withAlphaComponent(0.38).cgColor
    /// Copy and Save: 13-point labels in capsules taller than they are padded.
    static let centerButtonSize = CGSize(width: 60, height: 26)
    static let centerSpacing: CGFloat = 8
    static let cornerButtonSize: CGFloat = 22
    /// From the card's edge to a corner button.
    static let cornerInset: CGFloat = 10

    private func textButton(_ title: String, _ toolTip: String, _ action: Selector) -> NSButton {
        let button = CardButton(title: title, toolTip: toolTip, target: self, action: action)
        button.heightAnchor.constraint(equalToConstant: Self.centerButtonSize.height).isActive = true
        return button
    }

    private func iconButton(_ symbol: String, _ label: String, _ toolTip: String, _ action: Selector) -> NSButton {
        CardButton(image: Icon.image(symbol, label, for: .card), label: label, toolTip: toolTip, target: self, action: action)
    }

    /// What the recording's badge says; nil on a screenshot's card, and while
    /// an upload's status hides it.
    var badgeText: String? { badgeView.flatMap { $0.isHidden ? nil : $0.badge.text } }

    /// Every button the card offers now, for tests.
    var allButtons: [NSButton] {
        if let uploadLook { return uploadLook == .uploading ? [cancelUploadButton].compactMap { $0 } : [] }
        return (isMaking ? [cancelButton].compactMap { $0 } : centerButtons) + cornerButtons.filter { $0 !== trimButton || isVideo }
    }
    /// How far the ring has gone; nil without one.
    var progress: Double? { progressRing.isHidden ? nil : progressRing.strokeEnd }
    /// How far the upload bar has gone; nil without one.
    var uploadProgress: Double? { uploadLook == .uploading ? Double(barFill.strokeEnd) : nil }
    /// What an upload's status says; nil when none shows.
    var statusText: String? { uploadLook == nil ? nil : statusLabel.stringValue }
    /// The check mark of "Link copied" shows.
    var showsStatusGlyph: Bool { uploadLook != nil && !statusGlyph.isHidden }
    /// Where the status's words are, in the card.
    var statusTextFrame: CGRect { statusLabel.convert(statusLabel.bounds, to: self) }
    /// Where the check mark is, in the card; nil when it is not shown.
    var statusGlyphFrame: CGRect? { showsStatusGlyph ? statusGlyph.convert(statusGlyph.bounds, to: self) : nil }
    /// Where the upload bar runs, in the card, ends and line included.
    private(set) var uploadBarFrame: CGRect = .zero

    /// Shows or hides the hover scrim at once, for renders in tests.
    func showHoverForSnapshot(_ shown: Bool) {
        hoverLayer.alphaValue = shown ? 1 : 0
    }

    // MARK: Status

    private func buildStatus() {
        statusContainer.frame = bounds
        statusContainer.autoresizingMask = [.width, .height]
        statusContainer.wantsLayer = true
        addSubview(statusContainer)

        // A circle from 12 o'clock, clockwise (the layer is y-up).
        let path = CGMutablePath()
        path.addArc(center: CGPoint(x: bounds.midX, y: bounds.midY), radius: OverlayLayout.progressRingRadius,
                    startAngle: .pi / 2, endAngle: .pi / 2 - 2 * .pi, clockwise: true)
        progressTrack.path = path
        progressRing.path = path
        // The bar's path follows the card's size (`layOutUploadBar`).
        for (shape, track) in [(progressTrack, true), (progressRing, false), (barTrack, true), (barFill, false)] {
            shape.fillColor = nil
            shape.strokeColor = (track ? OverlayLayout.progressTrack : Brand.accent).cgColor
            shape.lineWidth = OverlayLayout.progressLineWidth
            shape.lineCap = .round
            shape.isHidden = true
            statusContainer.layer?.addSublayer(shape)
        }

        statusLabel.font = Typography.cardStatus
        statusLabel.textColor = OverlayLayout.statusInk
        statusLabel.alignment = .center
        statusLabel.maximumNumberOfLines = OverlayLayout.statusMaxLines
        statusLabel.lineBreakMode = .byWordWrapping
        statusLabel.cell?.truncatesLastVisibleLine = true
        statusLabel.isSelectable = false
        statusLabel.preferredMaxLayoutWidth = max(bounds.width - 2 * OverlayLayout.statusTextInset, 0)  // and in `layout`
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        statusGlyph.image = Icon.image(.done, "Link copied", for: .cardStatus)
        statusGlyph.contentTintColor = OverlayLayout.statusInk
        statusStack.setViews([statusGlyph, statusLabel], in: .center)
        statusStack.orientation = .vertical
        statusStack.alignment = .centerX
        statusStack.spacing = OverlayLayout.statusGlyphGap
        statusStack.translatesAutoresizingMaskIntoConstraints = false
        statusStack.isHidden = true
        statusContainer.addSubview(statusStack)
        let inset = OverlayLayout.statusTextInset
        NSLayoutConstraint.activate([
            statusStack.centerXAnchor.constraint(equalTo: statusContainer.centerXAnchor),
            statusStack.centerYAnchor.constraint(equalTo: statusContainer.centerYAnchor),
            statusLabel.widthAnchor.constraint(lessThanOrEqualTo: statusContainer.widthAnchor, constant: -2 * inset),
        ])

        // Above the status: the cancel at the bar's right end, where the
        // upload button was pressed.
        statusControls.frame = bounds
        statusControls.autoresizingMask = [.width, .height]
        addSubview(statusControls)
        let cancel = CardButton(image: Icon.image(.close, "Cancel Upload", for: .card), label: "Cancel Upload", toolTip: "Cancel Upload",
                                target: self, action: #selector(cancelUploadClicked))
        cancel.translatesAutoresizingMaskIntoConstraints = false
        cancel.isHidden = true
        statusControls.addSubview(cancel)
        NSLayoutConstraint.activate([
            cancel.widthAnchor.constraint(equalToConstant: Self.cornerButtonSize),
            cancel.heightAnchor.constraint(equalToConstant: Self.cornerButtonSize),
            cancel.trailingAnchor.constraint(equalTo: statusControls.trailingAnchor, constant: -Self.cornerInset),
            cancel.bottomAnchor.constraint(equalTo: statusControls.bottomAnchor, constant: -Self.cornerInset),
        ])
        cancelUploadButton = cancel
    }

    /// The bar runs from the card's leading inset to just short of the cancel
    /// button, level with its middle.
    private func layOutUploadBar() {
        let line = OverlayLayout.progressLineWidth
        let midY = Self.cornerInset + Self.cornerButtonSize / 2
        let start = OverlayLayout.uploadBarInset
        let end = bounds.width - Self.cornerInset - Self.cornerButtonSize - OverlayLayout.uploadBarGap
        uploadBarFrame = CGRect(x: start, y: midY - line / 2, width: max(end - start, line), height: line)
        // Round caps reach half the line past each end of the path.
        let path = CGMutablePath()
        path.move(to: CGPoint(x: uploadBarFrame.minX + line / 2, y: midY))
        path.addLine(to: CGPoint(x: uploadBarFrame.maxX - line / 2, y: midY))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        barTrack.path = path
        barFill.path = path
        CATransaction.commit()
    }

    @MainActor
    func setStatus(_ status: CardStatus) {
        cancelStatusEnd?()
        cancelStatusEnd = nil
        statusNumber += 1
        toolTip = nil
        var isMaking = false
        if case .making = status { isMaking = true }
        if isMaking != self.isMaking { setMaking(isMaking) }
        progressTrack.isHidden = !isMaking
        progressRing.isHidden = !isMaking
        switch status {
        case .idle:
            showUpload(nil)
        case .making(let fraction):
            showUpload(nil)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            progressRing.strokeEnd = CGFloat(min(max(fraction, 0), 1))
            CATransaction.commit()
        case .uploading(let fraction):
            // A new upload's bar starts where it is; it never runs back.
            let wasUploading = uploadLook == .uploading
            showUpload(.uploading, text: "Uploading…")
            setBar(fraction, animated: wasUploading)
        case .done(_, let isPublic):
            showUpload(.outcome, text: isPublic ? "Link copied" : "Link copied (private)", glyph: true)
            endStatusLater()
        case .failed(let message):
            showUpload(.outcome, text: message)
            toolTip = message
            endStatusLater()
        }
    }

    /// Shows an upload's look, or none. While one shows, the card is dimmed
    /// and its hover buttons and badge are hidden.
    @MainActor
    private func showUpload(_ look: UploadLook?, text: String = "", glyph: Bool = false) {
        let wasShown = uploadLook != nil
        uploadLook = look
        statusLabel.stringValue = text
        statusGlyph.isHidden = !glyph
        statusStack.isHidden = look == nil
        barTrack.isHidden = look != .uploading
        barFill.isHidden = look != .uploading
        cancelUploadButton?.isHidden = look != .uploading
        hoverLayer.isHidden = look != nil
        badgeView?.isHidden = look != nil
        statusDim.isHidden = look == nil && !isMaking
        setAccessibilityValue(look == nil ? nil : text)
        if look != nil {
            if !wasShown {
                statusStack.alphaValue = 0
                statusDim.alphaValue = 0
            }
            // Fades in; and back, should it have been fading out.
            if statusStack.alphaValue < 1 || statusDim.alphaValue < 1 { fade([statusStack, statusDim], to: 1) }
        } else if wasShown {
            statusStack.alphaValue = 1
            statusDim.alphaValue = 1
            // A pointer still on the card gets its buttons back.
            if isHovering {
                hoverLayer.alphaValue = 0
                fade([hoverLayer], to: 1)
            }
        }
    }

    /// The bar's coloured part, with the app's motion while on screen.
    @MainActor
    private func setBar(_ fraction: Double, animated: Bool) {
        let from = barFill.strokeEnd
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        barFill.strokeEnd = CGFloat(min(max(fraction, 0), 1))
        CATransaction.commit()
        if animated && isOnScreen && Motion.currentDuration > 0 && from != barFill.strokeEnd {
            Motion.animate(barFill, from: ["strokeEnd": from])
        }
    }

    /// "Link copied" or a failure fades after a while.
    @MainActor
    private func endStatusLater() {
        let number = statusNumber
        cancelStatusEnd = scheduleStatusEnd(OverlayLayout.statusShowTime) { [weak self] in
            guard let self, self.statusNumber == number else { return }
            self.cancelStatusEnd = nil
            self.fade([self.statusStack, self.statusDim], to: 0) { [weak self] in
                guard let self, self.statusNumber == number else { return }
                self.toolTip = nil
                self.showUpload(nil)
            }
        }
    }

    private var isOnScreen: Bool { window?.isVisible == true && !isHiddenOrHasHiddenAncestor }

    /// With the app's motion while the card is on screen; at once otherwise.
    @MainActor
    private func fade(_ views: [NSView], to alpha: CGFloat, then completion: (() -> Void)? = nil) {
        guard isOnScreen else {
            views.forEach { $0.alphaValue = alpha }
            completion?()
            return
        }
        Motion.animate({ views.forEach { $0.animator().alphaValue = alpha } }, completion: completion)
    }

    @MainActor
    private func setMaking(_ isMaking: Bool) {
        self.isMaking = isMaking
        statusDim.isHidden = !isMaking && uploadLook == nil
        // One dim is enough.
        hoverLayer.layer?.backgroundColor = isMaking ? nil : Self.dim
        centerStack.isHidden = isMaking
        cancelButton?.isHidden = !isMaking
        showMedia()
    }

    // MARK: Actions

    @objc private func cancelClicked() { MainActor.assumeIsolated { delegate?.thumbnailCancel(captureID) } }
    @objc private func cancelUploadClicked() { MainActor.assumeIsolated { delegate?.thumbnailCancelUpload(captureID) } }
    @objc private func copyClicked() { MainActor.assumeIsolated { delegate?.thumbnailCopy(captureID) } }
    @objc private func saveClicked() { MainActor.assumeIsolated { delegate?.thumbnailSave(captureID) } }
    @objc private func closeClicked() { MainActor.assumeIsolated { delegate?.thumbnailClose(captureID) } }
    @objc private func pinClicked() { MainActor.assumeIsolated { delegate?.thumbnailPin(captureID) } }
    @objc private func annotateClicked() { MainActor.assumeIsolated { delegate?.thumbnailAnnotate(captureID) } }
    @objc private func trimClicked() { MainActor.assumeIsolated { delegate?.thumbnailTrim(captureID) } }
    private func openClicked() { MainActor.assumeIsolated { delegate?.thumbnailOpen(captureID) } }
    @objc private func uploadClicked() { MainActor.assumeIsolated { delegate?.thumbnailUpload(captureID) } }

    // MARK: Keyboard (only after a click made the panel key)

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
              let key = event.charactersIgnoringModifiers?.lowercased() else {
            return super.performKeyEquivalent(with: event)
        }
        switch key {
        case "c": copyClicked()
        case "s": saveClicked()
        case "w": closeClicked()
        case "u" where showsUpload: uploadClicked()
        case "e" where !isRecording: annotateClicked()
        case "e" where isVideo: trimClicked()
        default: return super.performKeyEquivalent(with: event)
        }
        return true
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {   // Esc
            escape()
        } else {
            super.keyDown(with: event)
        }
    }

    override func cancelOperation(_ sender: Any?) {
        escape()
    }

    private func escape() {
        // Only a card that was clicked closes on Esc. One that was merely
        // handed key status (a pin with the keyboard closed) stays.
        if let panel = window as? QuickAccessPanel, !panel.hasKeyboardFromClick { return }
        MainActor.assumeIsolated { delegate?.thumbnailEscape(captureID) }
    }

    // MARK: Mouse: click to take the keyboard, drag to export

    override func mouseDown(with event: NSEvent) {
        mouseDownEvent = event
        if event.clickCount == 2 {
            mouseDownEvent = nil
            isRecording ? openClicked() : annotateClicked()
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let down = mouseDownEvent else { return }
        let start = down.locationInWindow, now = event.locationInWindow
        guard hypot(now.x - start.x, now.y - start.y) > 3 else { return }
        mouseDownEvent = nil
        beginDrag(with: down)
    }

    override func mouseUp(with event: NSEvent) {
        if mouseDownEvent != nil {
            // A plain click: take the keyboard without activating the app.
            (window as? QuickAccessPanel)?.takeKeyboard()
            window?.makeFirstResponder(self)
        }
        mouseDownEvent = nil
    }

    override func rightMouseDown(with event: NSEvent) {
        let menu = delegate?.thumbnailMenu(captureID)
        if let menu {
            NSMenu.popUpContextMenu(menu, with: event, for: self)
        }
    }

    private func beginDrag(with event: NSEvent) {
        guard let url = MainActor.assumeIsolated({ delegate?.thumbnailDragFileURL(captureID) }) else { return }
        let item = NSDraggingItem(pasteboardWriter: url as NSURL)
        // The drag shows the capture at its own shape, not the card's.
        item.setDraggingFrame(imageView.frame.isEmpty ? bounds : imageView.frame, contents: imageView.image)
        beginDraggingSession(with: [item], event: event, source: self)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? [.copy] : []
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        MainActor.assumeIsolated { delegate?.thumbnailDragEnded(captureID, operation: operation) }
    }
}
