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
    /// The eye or Space: a large look at the capture, or the end of it.
    func thumbnailPreview(_ id: UUID)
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
    /// Two fingers on the card have gone `travel` (x right, y down).
    func thumbnailSwiping(_ id: UUID, travel: CGVector)
    /// They lifted; nil when the swipe was called off.
    func thumbnailSwipeEnded(_ id: UUID, travel: CGVector?)
}

extension ThumbnailViewDelegate {
    func thumbnailSwiping(_ id: UUID, travel: CGVector) {}
    func thumbnailSwipeEnded(_ id: UUID, travel: CGVector?) {}
}

/// A button that works on the first click in a non-key panel.
class FirstMouseButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// A light shape with dark content: a button on a card's hover scrim or on a
/// pinned image. Its colours are fixed, so it reads the same over any capture
/// and in light or dark appearance.
final class CardButton: FirstMouseButton {
    enum Shape { case capsule, circle }
    /// What is under the shape.
    enum Surface {
        /// A card's scrim, which is always a middle grey: a little of its
        /// tint shows through.
        case scrim
        /// A picture, of any colour: opaque, and set off by a shadow.
        case picture

        var fill: NSColor { self == .scrim ? NSColor(white: 1, alpha: 0.72) : NSColor(white: 0.9, alpha: 1) }
        var pressedFill: NSColor { self == .scrim ? NSColor(white: 1, alpha: 0.5) : NSColor(white: 0.75, alpha: 1) }
    }
    static let ink = NSColor(white: 0.08, alpha: 1)

    private let shape: Shape
    private let surface: Surface

    /// A text capsule. `toolTip` says what the title cannot (its shortcut).
    init(title: String, toolTip: String? = nil, target: AnyObject?, action: Selector) {
        shape = .capsule
        surface = .scrim
        super.init(frame: .zero)
        setUp(target: target, action: action)
        attributedTitle = NSAttributedString(string: title, attributes: [
            .font: Typography.card, .foregroundColor: Self.ink,
        ])
        self.toolTip = toolTip
    }

    /// A round glyph button. A glyph alone always has a tooltip: `toolTip`,
    /// or its `label`.
    init(image: NSImage?, label: String, toolTip: String? = nil, on surface: Surface = .scrim, target: AnyObject?, action: Selector) {
        shape = .circle
        self.surface = surface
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
        layer?.backgroundColor = surface.fill.cgColor
        if surface == .picture { Self.addShadow(to: layer) }
        // Fixed colours: never restyled by the window's appearance.
        appearance = NSAppearance(named: .aqua)
    }

    /// Sets a light shape off from the picture it lies on.
    static func addShadow(to layer: CALayer?) {
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = 0.18
        layer?.shadowRadius = 3
        layer?.shadowOffset = CGSize(width: 0, height: -1)
        layer?.masksToBounds = false
    }

    /// A check mark takes the place of the words: what the button does is done.
    func showDone() {
        if let layer { Motion.crossfade(layer, at: .hover) }
        image = Icon.image(.done, title, for: .card)
        contentTintColor = Self.ink
        imageScaling = .scaleNone
        imagePosition = .imageOnly
    }

    override func layout() {
        super.layout()
        layer?.cornerRadius = min(bounds.width, bounds.height) / 2
    }

    /// The frame is the shape: no hidden margins around it.
    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsetsZero }

    override func highlight(_ flag: Bool) {
        layer?.backgroundColor = (flag ? surface.pressedFill : surface.fill).cgColor
    }

    /// The second and later clicks of a multiple click do nothing.
    var takesOnlyTheFirstClick = false

    override func mouseDown(with event: NSEvent) {
        guard !takesOnlyTheFirstClick || event.clickCount <= 1 else { return }
        super.mouseDown(with: event)
    }
}

/// A container whose own area does not take clicks; its subviews still do,
/// while it can be seen and nothing covers it.
final class PassThroughView: NSView {
    /// Off while something covers it.
    var takesClicks = true

    override func hitTest(_ point: NSPoint) -> NSView? {
        // A button nobody can see is never pressed.
        guard takesClicks, alphaValue > 0 else { return nil }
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

/// One quick-access card: the capture covers a card of fixed size, and gives
/// way to a blurred copy of itself with the actions under the pointer.
final class ThumbnailView: NSView, NSDraggingSource {
    let captureID: UUID
    weak var delegate: ThumbnailViewDelegate?

    private let imageView = NonHittableImageView()
    /// Under the progress of a GIF being made.
    private let makingDim = NonHittableView()
    // Layered above the image: the scrim with its buttons, then the ring,
    // which is display-only so it never covers the buttons, then an upload's
    // status, which covers them all.
    private let hoverLayer = PassThroughView()
    /// The blurred copy under the buttons.
    private let scrim = NonHittableView()
    /// The inner half of the newest card's outline.
    let outline = CALayer()
    private let statusContainer = NonHittableView()
    private let progressTrack = CAShapeLayer()
    private let progressRing = CAShapeLayer()
    private let uploadStatus = UploadStatusView()
    private let centerStack = NSStackView()
    private var centerButtons: [NSButton] = []
    private var cancelButton: NSButton?
    private var cornerButtons: [NSButton] = []
    private var uploadButton: NSButton?
    /// On a recording's card, shown while that is a video.
    private var trimButton: NSButton?
    /// On a recording's card, shown once its file is there.
    private var previewButton: NSButton?
    /// False while there is no upload backend: no upload button, no ⌘U.
    /// Neither is offered while a GIF is being made.
    let showsUpload: Bool
    /// A recording can be neither annotated nor pinned, and shows its badge.
    private let isRecording: Bool
    private var media: (type: MediaType, duration: TimeInterval?)
    private var footer: MediaFooter?
    private var fileSize: Int64?
    /// Its GIF is being made: all there is to do is to call that off.
    private(set) var isMaking = false
    private var mouseDownEvent: NSEvent?
    private var isHovering = false
    /// Where the fingers of a swipe under way have gone.
    private var swipeTravel: CGVector?

    /// What an upload shows: under way (the words, the bar and cancel), or
    /// over (the words alone, for a while). nil from the moment it ends, while
    /// the status fades.
    private var uploadLook: UploadStatusView.Look?
    /// What VoiceOver was told last, so each change is told once.
    private var announced: String?
    /// Tells VoiceOver a status's words. Tests replace it.
    var announce: @MainActor (String) -> Void = { _ in }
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
    init(captureID: UUID, image: NSImage?, size: CGSize, showsUpload: Bool, media: MediaType = .image, duration: TimeInterval? = nil,
         fileSize: Int64? = nil) {
        self.captureID = captureID
        self.showsUpload = showsUpload
        isRecording = media.isRecording
        self.media = (media, duration)
        self.fileSize = fileSize
        super.init(frame: CGRect(origin: .zero, size: size))
        wantsLayer = true
        layer?.cornerRadius = OverlayLayout.cardCornerRadius
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.borderWidth = OverlayLayout.cardEdgeWidth
        layer?.borderColor = OverlayLayout.cardEdge.cgColor
        layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor

        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.wantsLayer = true
        addSubview(imageView)
        makingDim.frame = bounds
        makingDim.autoresizingMask = [.width, .height]
        makingDim.wantsLayer = true
        makingDim.layer?.backgroundColor = Self.dim
        makingDim.isHidden = true
        addSubview(makingDim)

        buildHoverLayer()
        buildOutline()
        buildStatus()
        // Once there is a layer for the blurred copy.
        setImage(image)
        showMedia()
        // VoiceOver reads what the card shows (`setStatus` sets its value).
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(isRecording ? String(localized: .cardRecording) : String(localized: .editorScreenshot))
        announce = { [weak self] text in
            guard let self else { return }
            NSAccessibility.post(element: self, notification: .announcementRequested,
                                 userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var acceptsFirstResponder: Bool { true }

    /// `image.size` is in the capture's points, all of it or the part that is
    /// shown; its pixels may be a downsampled copy.
    func setImage(_ image: NSImage?) {
        imageView.image = image
        let picture = image?.cgImage(forProposedRect: nil, context: nil, hints: nil)
        func backdrop(_ look: CardBackdrop.Look) -> CGImage? {
            picture.flatMap { CardBackdrop.image(from: $0, card: bounds.size, scale: 2, look: look) }
        }
        scrim.layer?.contents = backdrop(.hover)
        uploadStatus.setBackdrop(backdrop(.status))
        needsLayout = true
    }

    /// What kind of file the capture is now, how long it plays, and how large
    /// it is.
    func setMedia(_ type: MediaType, duration: TimeInterval?, fileSize: Int64? = nil) {
        media = (type, duration)
        self.fileSize = fileSize
        showMedia()
    }

    private var isVideo: Bool { media.type == .video && !isMaking }

    @MainActor
    private func showMedia() {
        trimButton?.isHidden = !isVideo
        previewButton?.isHidden = isMaking
        // A GIF being made is not there yet to be sent.
        uploadButton?.isHidden = isMaking
        footer?.removeFromSuperview()
        footer = MediaFooter(media: isMaking ? .gif : media.type, duration: media.duration, fileSize: isMaking ? nil : fileSize)
        guard let footer else { return }
        footer.frame = CGRect(x: 0, y: 0, width: bounds.width, height: MediaFooter.height)
        footer.autoresizingMask = [.width, .maxYMargin]
        footer.alphaValue = footerAlpha
        addSubview(footer, positioned: .below, relativeTo: hoverLayer)
    }

    /// The buttons take its place while the pointer is on the card.
    private var footerAlpha: CGFloat { isHovering ? 0 : 1 }

    /// The capture's frame inside the card.
    var imageFrame: CGRect { imageView.frame }

    override func layout() {
        super.layout()
        imageView.frame = OverlayLayout.imageFrame(for: imageView.image?.size ?? .zero, in: bounds.size)
    }

    // MARK: Swipe

    override func scrollWheel(with event: NSEvent) {
        // A mouse wheel has no phase, and gliding on after a lift is not a swipe.
        guard !event.phase.isEmpty, event.momentumPhase.isEmpty else { return super.scrollWheel(with: event) }
        swipe(phase: event.phase, deltaX: event.scrollingDeltaX, deltaY: event.scrollingDeltaY,
              inverted: event.isDirectionInvertedFromDevice)
    }

    /// The deltas are the event's; `inverted` is natural scrolling, under
    /// which they point the way the fingers go.
    func swipe(phase: NSEvent.Phase, deltaX: CGFloat, deltaY: CGFloat, inverted: Bool) {
        if phase.contains(.began) { swipeTravel = .zero }
        guard var travel = swipeTravel else { return }
        let sign: CGFloat = inverted ? 1 : -1
        travel.dx += deltaX * sign
        travel.dy += deltaY * sign
        swipeTravel = travel
        let over = !phase.intersection([.ended, .cancelled]).isEmpty
        if over { swipeTravel = nil }
        MainActor.assumeIsolated {
            if over {
                delegate?.thumbnailSwipeEnded(captureID, travel: phase.contains(.cancelled) ? nil : travel)
            } else {
                delegate?.thumbnailSwiping(captureID, travel: travel)
            }
        }
    }

    // MARK: Hover

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        var options: NSTrackingArea.Options = [.mouseEnteredAndExited, .activeAlways, .inVisibleRect]
        // So that leaving is told although coming was not.
        if isHovering { options.insert(.assumeInside) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: options, owner: self))
    }

    override func mouseEntered(with event: NSEvent) {
        setHovering(true)
    }

    override func mouseExited(with event: NSEvent) {
        setHovering(false)
    }

    /// The card came to lie under a pointer that did not move, which nobody
    /// is told.
    func pointerIsInside() {
        guard !isHovering else { return }
        setHovering(true)
        updateTrackingAreas()
    }

    /// The card is going: its buttons fade as when the pointer leaves.
    func pointerLeft() {
        trackingAreas.forEach(removeTrackingArea)
        Motion.animate(at: .hover) { hoverLayer.animator().alphaValue = 0 }
    }

    private func setHovering(_ hovering: Bool) {
        guard hovering != isHovering else { return }
        isHovering = hovering
        // The scrim and every button sit in `hoverLayer`, so they move as one.
        Motion.animate(at: .hover) {
            hoverLayer.animator().alphaValue = hovering ? 1 : 0
            footer?.animator().alphaValue = footerAlpha
        }
        MainActor.assumeIsolated { delegate?.thumbnailHoverChanged(captureID, isInside: hovering) }
    }

    private func buildHoverLayer() {
        hoverLayer.frame = bounds
        hoverLayer.autoresizingMask = [.width, .height]
        hoverLayer.wantsLayer = true
        hoverLayer.alphaValue = 0
        addSubview(hoverLayer)
        scrim.frame = bounds
        scrim.autoresizingMask = [.width, .height]
        scrim.wantsLayer = true
        scrim.layer?.contentsGravity = .resizeAspectFill
        scrim.layer?.backgroundColor = Self.scrimFill
        hoverLayer.addSubview(scrim)

        let copy = textButton(String(localized: .commonCopy), String(localized: .cardCopyTip), #selector(copyClicked))
        let save = textButton(String(localized: .commonSaveShort), String(localized: .cardSaveTip), #selector(saveClicked))
        centerButtons = [copy, save]
        centerStack.setViews(centerButtons, in: .center)
        centerStack.orientation = .vertical
        centerStack.spacing = Self.centerSpacing
        centerStack.translatesAutoresizingMaskIntoConstraints = false
        hoverLayer.addSubview(centerStack)
        let cancel = textButton(String(localized: .commonCancel), String(localized: .cardCancelGifTip), #selector(cancelClicked))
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
        ])

        // Each button has its own corner, whatever else the card offers:
        // (right, top).
        var corners: [(CardButton, (Bool, Bool))] = [(iconButton(.cardClose, String(localized: .commonClose), String(localized: .cardCloseTip), #selector(closeClicked)), (false, true))]
        if !isRecording {
            corners.append((iconButton(.cardPin, String(localized: .commonPin), String(localized: .commonPinToScreen), #selector(pinClicked)), (true, true)))
            corners.append((iconButton(.cardAnnotate, String(localized: .cardAnnotate), String(localized: .cardAnnotateTip), #selector(annotateClicked)), (false, false)))
        } else {
            let trim = iconButton(.cardTrim, String(localized: .cardTrim), String(localized: .cardTrimTip), #selector(trimClicked))
            trimButton = trim
            corners.append((trim, (false, false)))
            let preview = iconButton(.cardPreview, String(localized: .cardPreview), String(localized: .cardPreviewTip), #selector(previewClicked))
            previewButton = preview
            corners.append((preview, (true, true)))
        }
        if showsUpload {
            let upload = CardButton(image: Icon.image(.cardUpload, String(localized: .commonUpload), for: .card), label: String(localized: .commonUpload), toolTip: String(localized: .cardUploadTip),
                                    target: self, action: #selector(uploadClicked))
            // A double click would start it and, on the cancel that takes its
            // place, call it off.
            upload.takesOnlyTheFirstClick = true
            uploadButton = upload
            corners.append((upload, (true, false)))
        }
        cornerButtons = corners.map(\.0)
        let inset = Self.cornerInset
        for (button, corner) in corners {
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

    /// Over the capture while its GIF is being made: strong enough that the
    /// ring reads over anything.
    private static let dim = NSColor.black.withAlphaComponent(0.38).cgColor
    /// Under the buttons where there is no picture to blur: as light as the
    /// blurred copy of a white one.
    private static let scrimFill = NSColor(white: CardBackdrop.hoverGrey, alpha: 1).cgColor
    /// Copy and Save: capsules as wide as their words and this on each side.
    static let centerButtonHeight: CGFloat = 27
    static let centerButtonPadding: CGFloat = 11
    static let centerSpacing: CGFloat = 10
    static let cornerButtonSize: CGFloat = 22
    /// From the card's edge to a corner button.
    static let cornerInset: CGFloat = 6

    private func textButton(_ title: String, _ toolTip: String, _ action: Selector) -> NSButton {
        let button = CardButton(title: title, toolTip: toolTip, target: self, action: action)
        let words = button.attributedTitle.size().width
        NSLayoutConstraint.activate([
            button.heightAnchor.constraint(equalToConstant: Self.centerButtonHeight),
            button.widthAnchor.constraint(equalToConstant: ceil(words) + 2 * Self.centerButtonPadding),
        ])
        return button
    }

    private func iconButton(_ glyph: Icon.Role, _ label: String, _ toolTip: String, _ action: Selector) -> CardButton {
        CardButton(image: Icon.image(glyph, label, for: .card), label: label, toolTip: toolTip, target: self, action: action)
    }

    /// What the recording's badge says; nil on a screenshot's card.
    var badgeText: String? { footer?.text }
    /// How large the recording's file is, as its badge says it.
    var badgeSizeText: String? { footer?.sizeText }

    /// Copy is done: its button says so, and the card takes no more clicks.
    func showCopied() {
        (centerButtons.first as? CardButton)?.showDone()
        hoverLayer.takesClicks = false
    }

    /// Every button the card offers now, for tests.
    var allButtons: [NSButton] {
        if let uploadLook { return uploadLook == .uploading ? [uploadStatus.cancelButton] : [] }
        return (isMaking ? [cancelButton].compactMap { $0 } : centerButtons) + cornerButtons.filter { !$0.isHidden }
    }
    /// The font of an upload's words.
    var statusFont: NSFont? { uploadStatus.font }
    /// The scrim's buttons, whatever shows, for tests.
    var hoverButtons: [NSButton] { centerButtons + cornerButtons }
    /// The blurred copy the buttons are on, for tests.
    var hasScrimPicture: Bool { scrim.layer?.contents != nil }
    /// How far the ring has gone; nil without one.
    var progress: Double? { progressRing.isHidden ? nil : progressRing.strokeEnd }
    /// How far the upload bar has gone; nil without one.
    var uploadProgress: Double? { uploadLook == .uploading ? uploadStatus.progress : nil }
    /// What an upload's status says; nil when none shows.
    var statusText: String? { uploadLook == nil ? nil : uploadStatus.text }
    /// The check mark of "Link copied" shows.
    var showsStatusGlyph: Bool { uploadLook != nil && uploadStatus.showsGlyph }
    /// Where the status's words are, in the card.
    var statusTextFrame: CGRect { uploadStatus.convert(uploadStatus.textFrame, to: self) }
    /// Where the check mark is, in the card; nil when it is not shown.
    var statusGlyphFrame: CGRect? { showsStatusGlyph ? uploadStatus.convert(uploadStatus.glyphFrame, to: self) : nil }
    /// Where the upload bar runs, in the card, ends and line included.
    var uploadBarFrame: CGRect { uploadStatus.convert(uploadStatus.barFrame, to: self) }
    /// The hover scrim's opacity as set (not as drawn mid-animation).
    var hoverAlpha: CGFloat { hoverLayer.isHidden ? 0 : hoverLayer.alphaValue }
    /// What covers the capture while an upload's status shows.
    var statusCover: NSView { uploadStatus }
    /// The hover scrim with its buttons.
    var hoverLayerView: NSView { hoverLayer }

    /// Shows or hides the hover scrim at once, for renders in tests.
    func showHoverForSnapshot(_ shown: Bool) {
        hoverLayer.alphaValue = shown ? 1 : 0
        isHovering = shown
        footer?.alphaValue = footerAlpha
    }

    /// How much of the recording's badge shows.
    var badgeOpacity: CGFloat? { footer?.alphaValue }

    private func buildOutline() {
        OverlayLayout.setOutline(outline, around: bounds)
        let view = NonHittableView(frame: bounds)
        view.wantsLayer = true
        view.layer?.addSublayer(outline)
        addSubview(view)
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
        for (shape, color) in [(progressTrack, OverlayLayout.progressTrack), (progressRing, Brand.accent)] {
            shape.path = path
            shape.fillColor = nil
            shape.strokeColor = color.cgColor
            shape.lineWidth = OverlayLayout.progressLineWidth
            shape.lineCap = .round
            shape.isHidden = true
            statusContainer.layer?.addSublayer(shape)
        }

        // Over everything, the scrim included: an upload's status.
        uploadStatus.frame = bounds
        uploadStatus.autoresizingMask = [.width, .height]
        uploadStatus.isHidden = true
        uploadStatus.onCancel = { [weak self] in self?.cancelUploadClicked() }
        addSubview(uploadStatus)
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
            // A new upload's bar starts empty; it never runs back.
            let wasUploading = uploadLook == .uploading
            showUpload(.uploading, text: String(localized: .cardUploading))
            uploadStatus.setProgress(fraction, animated: wasUploading && isOnScreen && Motion.currentDuration > 0)
        case .done(_, let isPublic):
            showUpload(.outcome, text: isPublic ? String(localized: .noticeLinkCopied) : String(localized: .cardLinkCopiedPrivate), glyph: true)
            endStatusLater()
        case .failed(let message):
            showUpload(.outcome, text: message)
            toolTip = message
            endStatusLater()
        }
    }

    /// Shows an upload's look, or ends it. The status comes in over the card
    /// as it is, hover scrim and all, and goes from over it, so no moment is
    /// brighter than the card before and after: the scrim stays as the pointer
    /// has it throughout. While a status shows, none of the scrim's buttons
    /// takes a click; they are back before the status goes.
    @MainActor
    private func showUpload(_ look: UploadStatusView.Look?, text: String = "", glyph: Bool = false) {
        let wasShown = uploadLook != nil
        uploadLook = look
        if let look {
            uploadStatus.show(look, text: text, showsGlyph: glyph)
            hoverLayer.takesClicks = false
            setAccessibilityValue(text)
            if text != announced {
                announced = text
                announce(text)
            }
            if !wasShown { fade(uploadStatus, to: 1) }
        } else if wasShown {
            uploadStatus.end()
            hoverLayer.takesClicks = true
            setAccessibilityValue(nil)
            announced = nil
            // Hidden once faded, unless a look came back meanwhile: a status
            // without one (idle, a GIF being made) leaves it to go.
            fade(uploadStatus, to: 0) { [weak self] in
                guard let self, self.uploadLook == nil else { return }
                self.uploadStatus.isHidden = true
            }
        }
    }

    /// "Link copied" or a failure fades after a while.
    @MainActor
    private func endStatusLater() {
        let number = statusNumber
        cancelStatusEnd = scheduleStatusEnd(OverlayLayout.statusShowTime) { [weak self] in
            guard let self, self.statusNumber == number else { return }
            self.cancelStatusEnd = nil
            self.toolTip = nil
            self.showUpload(nil)
        }
    }

    private var isOnScreen: Bool { window?.isVisible == true && !isHiddenOrHasHiddenAncestor }

    /// `view` goes to `alpha` from what is drawn now (from nothing while it
    /// is hidden), with the app's motion while the card is on screen, and at
    /// once otherwise or under Reduce Motion. `completion` runs once it is
    /// there.
    @MainActor
    private func fade(_ view: NSView, to alpha: CGFloat, then completion: (() -> Void)? = nil) {
        let from = view.isHidden ? 0 : view.layer?.presentation()?.opacity ?? Float(view.alphaValue)
        view.isHidden = false
        view.alphaValue = alpha
        guard isOnScreen, Motion.currentDuration > 0, let layer = view.layer, from != Float(alpha) else {
            completion?()
            return
        }
        CATransaction.begin()
        CATransaction.setCompletionBlock { MainActor.assumeIsolated { completion?() } }
        Motion.animate(layer, from: ["opacity": from])
        CATransaction.commit()
    }

    @MainActor
    private func setMaking(_ isMaking: Bool) {
        self.isMaking = isMaking
        makingDim.isHidden = !isMaking
        // One dim is enough.
        scrim.isHidden = isMaking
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
    @objc private func previewClicked() { MainActor.assumeIsolated { delegate?.thumbnailPreview(captureID) } }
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
        case "u" where showsUpload && !isMaking: uploadClicked()
        case "e" where !isRecording: annotateClicked()
        case "e" where isVideo: trimClicked()
        default: return super.performKeyEquivalent(with: event)
        }
        return true
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {   // Esc
            escape()
        } else if event.keyCode == 49, !event.isARepeat {   // Space
            previewClicked()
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

    /// The picture under the pointer while it is dragged.
    private var dragFrame: CGRect {
        guard let size = imageView.image?.size, size.width > 0, size.height > 0 else { return bounds }
        let zoom = min(bounds.width / size.width, bounds.height / size.height, 1)
        let fitted = CGSize(width: size.width * zoom, height: size.height * zoom)
        return CGRect(x: bounds.midX - fitted.width / 2, y: bounds.midY - fitted.height / 2, width: fitted.width, height: fitted.height)
    }

    private func beginDrag(with event: NSEvent) {
        guard let url = MainActor.assumeIsolated({ delegate?.thumbnailDragFileURL(captureID) }) else { return }
        let item = NSDraggingItem(pasteboardWriter: url as NSURL)
        // The drag shows the capture at its own shape, whole, on the card.
        item.setDraggingFrame(dragFrame, contents: imageView.image)
        beginDraggingSession(with: [item], event: event, source: self)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? [.copy] : []
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        MainActor.assumeIsolated { delegate?.thumbnailDragEnded(captureID, operation: operation) }
    }
}
