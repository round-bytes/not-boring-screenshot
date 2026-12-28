import AppKit

/// The controls over a pinned image while the pointer is on it: close, the
/// size readout, lock, and a handle for dragging the file into another app.
/// Hidden controls take no clicks.
final class PinControlsView: NSView {
    static let closeTip = String(localized: .pinCloseTip)
    static let sizeTip = String(localized: .pinSizeTip)
    static let lockTip = String(localized: .pinLockTip)
    static let unlockTip = String(localized: .pinUnlock)
    static let dragTip = String(localized: .pinDragTip)

    let closeButton: CardButton
    let lockButton: CardButton
    let sizeReadout = PinSizeReadout()
    let dragHandle = PinDragHandle()

    var onClose: (() -> Void)?
    var onActualSize: (() -> Void)?
    var onLock: (() -> Void)?

    /// Whether the controls are showing (or fading in).
    private(set) var isShown = false
    /// The frames now in use, for tests.
    private(set) var layoutInUse = PinLayout.none

    init() {
        closeButton = CardButton(image: Icon.image(.close, String(localized: .commonClose), for: .card), label: String(localized: .commonClose), toolTip: Self.closeTip,
                                 target: nil, action: #selector(closeClicked))
        lockButton = CardButton(image: Icon.image(.padlockOpen, String(localized: .pinLock), for: .card), label: String(localized: .pinLock), toolTip: Self.lockTip,
                                target: nil, action: #selector(lockClicked))
        super.init(frame: .zero)
        closeButton.target = self
        lockButton.target = self
        sizeReadout.target = self
        sizeReadout.action = #selector(sizeClicked)
        sizeReadout.toolTip = Self.sizeTip
        dragHandle.toolTip = Self.dragTip
        for view in [closeButton, sizeReadout, lockButton, dragHandle] as [NSView] { addSubview(view) }
        alphaValue = 0
        place()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// The pin's size relative to the capture's own, shown as a percentage.
    var zoom: Double = 1 { didSet { sizeReadout.show(zoom: zoom) } }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        place()
    }

    private func place() {
        let layout = PinLayout.controls(in: bounds.size)
        layoutInUse = layout
        for (view, frame) in [(closeButton, layout.close), (sizeReadout, layout.size), (lockButton, layout.lock),
                              (dragHandle, layout.drag)] as [(NSView, CGRect?)] {
            view.isHidden = frame == nil
            if let frame { view.frame = frame }
        }
    }

    /// Shows or hides the controls; a fade unless `animated` is false.
    func setShown(_ shown: Bool, animated: Bool = true) {
        guard shown != isShown else { return }
        isShown = shown
        if animated {
            Motion.animate { animator().alphaValue = shown ? 1 : 0 }
        } else {
            alphaValue = shown ? 1 : 0
        }
    }

    /// Only the controls take clicks, and only while they show; the rest of
    /// the pin stays draggable.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard isShown else { return nil }
        let hit = super.hitTest(point)
        return hit === self ? nil : hit
    }

    @objc private func closeClicked() { onClose?() }
    @objc private func lockClicked() { onLock?() }
    @objc private func sizeClicked() { onActualSize?() }
}

/// The pin's size as a percentage, white on a dark capsule so it reads over
/// any image. A click returns the pin to its actual size.
final class PinSizeReadout: FirstMouseButton {
    static let fill = NSColor(white: 0, alpha: 0.62)
    static let pressedFill = NSColor(white: 0, alpha: 0.8)

    init() {
        super.init(frame: .zero)
        isBordered = false
        wantsLayer = true
        layer?.backgroundColor = Self.fill.cgColor
        setAccessibilityLabel(String(localized: .commonSize))
        show(zoom: 1)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func show(zoom: Double) {
        attributedTitle = NSAttributedString(string: Self.text(zoom: zoom), attributes: [
            .font: Typography.pinReadout, .foregroundColor: NSColor.white,
        ])
    }

    static func text(zoom: Double) -> String {
        "\(Int((zoom * 100).rounded()))%"
    }

    override func layout() {
        super.layout()
        layer?.cornerRadius = bounds.height / 2
    }

    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsetsZero }

    override func highlight(_ flag: Bool) {
        layer?.backgroundColor = (flag ? Self.pressedFill : Self.fill).cgColor
    }
}

/// The handle at the bottom of a pin. Dragging the pin itself moves it, so
/// the file is dragged out from here: a grip, a page, a grip.
final class PinDragHandle: NSView, NSDraggingSource {
    /// The file to drag: a copy with the capture's readable name.
    var fileURL: (() -> URL?)?
    /// The picture shown under the pointer during the drag.
    var dragImage: (() -> NSImage?)?
    var onDragEnded: ((NSDragOperation) -> Void)?
    /// The longest side of the picture under the pointer.
    static let dragImageSide: CGFloat = 160

    private var mouseDownEvent: NSEvent?
    private let glyphs: [NSImageView]

    init() {
        let side = Icon.drawnSide(for: .card)
        glyphs = [Icon.Role.grip, .file, .grip].map { role in
            let view = NonHittableImageView(frame: CGRect(x: 0, y: 0, width: side, height: side))
            view.image = Icon.image(role, "", for: .card)
            view.imageScaling = .scaleNone
            view.contentTintColor = CardButton.ink
            view.alphaValue = role == .grip ? 0.45 : 1
            return view
        }
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = CardButton.fill.cgColor
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = 0.18
        layer?.shadowRadius = 3
        layer?.shadowOffset = CGSize(width: 0, height: -1)
        layer?.masksToBounds = false
        appearance = NSAppearance(named: .aqua)
        glyphs.forEach(addSubview)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(String(localized: .pinDragTip))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layout() {
        super.layout()
        layer?.cornerRadius = bounds.height / 2
        let side = Icon.drawnSide(for: .card)
        let spacing: CGFloat = 1
        let total = side * CGFloat(glyphs.count) + spacing * CGFloat(glyphs.count - 1)
        var x = ((bounds.width - total) / 2).rounded()
        for glyph in glyphs {
            glyph.frame = CGRect(x: x, y: ((bounds.height - side) / 2).rounded(), width: side, height: side)
            x += side + spacing
        }
    }

    /// A drag here carries the file; it never moves the pin.
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        mouseDownEvent = event
    }

    override func mouseDragged(with event: NSEvent) {
        guard let down = mouseDownEvent else { return }
        let start = down.locationInWindow, now = event.locationInWindow
        guard hypot(now.x - start.x, now.y - start.y) > 3 else { return }
        mouseDownEvent = nil
        beginDrag(with: down)
    }

    override func mouseUp(with event: NSEvent) {
        mouseDownEvent = nil
    }

    private func beginDrag(with event: NSEvent) {
        guard let url = fileURL?() else { return }
        let item = NSDraggingItem(pasteboardWriter: url as NSURL)
        let image = dragImage?()
        item.setDraggingFrame(Self.dragFrame(imageSize: image?.size ?? bounds.size, around: CGPoint(x: bounds.midX, y: bounds.midY)),
                              contents: image)
        beginDraggingSession(with: [item], event: event, source: self)
    }

    /// The picture fitted into `dragImageSide`, centred on `centre`.
    static func dragFrame(imageSize: CGSize, around centre: CGPoint) -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0 else { return CGRect(origin: centre, size: .zero) }
        let scale = min(1, dragImageSide / max(imageSize.width, imageSize.height))
        let size = CGSize(width: (imageSize.width * scale).rounded(), height: (imageSize.height * scale).rounded())
        return CGRect(x: centre.x - size.width / 2, y: centre.y - size.height / 2, width: size.width, height: size.height)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? [.copy] : []
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        onDragEnded?(operation)
    }
}

/// The one control a locked pin has: a closed padlock that appears where the
/// lock button was while the pointer is over the pin, and unlocks it. A
/// locked pin lets every click through, so the button lives in a small panel
/// of its own above the pin. It is this app's capture chrome and never
/// appears in a capture.
final class PinUnlockPanel: NSPanel {
    let button: CardButton
    var onUnlock: (() -> Void)?

    init() {
        button = CardButton(image: Icon.image(.padlockClosed, String(localized: .pinUnlock), for: .card), label: String(localized: .pinUnlock),
                            toolTip: PinControlsView.unlockTip, target: nil, action: #selector(unlockClicked))
        let side = PinLayout.buttonDiameter
        super.init(contentRect: CGRect(x: 0, y: 0, width: side, height: side), styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        isMovable = false
        animationBehavior = .none
        allowsToolTipsWhenApplicationIsInactive = true
        // Shown only while the pointer is over its pin.
        alphaValue = 0
        ignoresMouseEvents = true
        button.target = self
        button.frame = CGRect(x: 0, y: 0, width: side, height: side)
        button.autoresizingMask = [.width, .height]
        contentView = button
    }

    /// It never takes the keyboard from anyone.
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    @objc private func unlockClicked() { onUnlock?() }
}
