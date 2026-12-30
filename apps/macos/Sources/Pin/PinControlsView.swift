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
                                 on: .picture, target: nil, action: #selector(closeClicked))
        lockButton = CardButton(image: Icon.image(.pinOpen, String(localized: .pinLock), for: .card), label: String(localized: .pinLock), toolTip: Self.lockTip,
                                on: .picture, target: nil, action: #selector(lockClicked))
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

/// The pin's size as a percentage, white on a capsule: a faint light one over
/// a dark picture, and a dark one over any other so that it reads. A click returns the pin to its actual size.
final class PinSizeReadout: FirstMouseButton {
    /// Whether what is behind it is dark.
    var isOnDark = false { didSet { paint(pressed: false) } }

    private func paint(pressed: Bool) {
        layer?.backgroundColor = (isOnDark ? NSColor(white: 1, alpha: pressed ? 0.24 : 0.11) : NSColor(white: 0, alpha: pressed ? 0.8 : 0.62)).cgColor
    }

    /// Whether white words read on the upper middle of `image`, where the
    /// size is shown; `size` is the picture's in points.
    static func isDark(_ image: CGImage, size: CGSize) -> Bool {
        guard size.width > 0, size.height > 0 else { return false }
        let x = CGFloat(image.width) / size.width, y = CGFloat(image.height) / size.height
        let height = min(size.height, 2 * PinLayout.inset + PinLayout.buttonDiameter), width = min(size.width, PinLayout.readoutSize.width)
        var bytes = [UInt8](repeating: 0, count: 4)
        guard let part = image.cropping(to: CGRect(x: (size.width - width) / 2 * x, y: 0, width: width * x, height: height * y).integral),
              let context = CGContext(data: &bytes, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
        context.interpolationQuality = .medium
        context.draw(part, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        // A clear picture shows what is under the pin, which may be anything.
        return bytes[3] > 250 && 0.2126 * Double(bytes[0]) + 0.7152 * Double(bytes[1]) + 0.0722 * Double(bytes[2]) < 145
    }

    init() {
        super.init(frame: .zero)
        isBordered = false
        wantsLayer = true
        paint(pressed: false)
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
        paint(pressed: flag)
    }
}

/// The handle at the bottom of a pin. Dragging the pin itself moves it, so
/// the file is dragged out from here: three short lines on either side of a
/// page.
final class PinDragHandle: NSView, NSDraggingSource {
    /// The file to drag: a copy with the capture's readable name.
    var fileURL: (() -> URL?)?
    /// The picture shown under the pointer during the drag.
    var dragImage: (() -> NSImage?)?
    var onDragEnded: ((NSDragOperation) -> Void)?
    /// The longest side of the picture under the pointer.
    static let dragImageSide: CGFloat = 160
    /// Softer than the round buttons'.
    private static let ink = NSColor(white: 0.29, alpha: 1)

    private var mouseDownEvent: NSEvent?
    private let glyphs: [NSImageView]

    init() {
        let side = Icon.drawnSide(for: .card)
        glyphs = [Icon.Role.dragGrip, .file, .dragGrip].map { role in
            let view = NonHittableImageView(frame: CGRect(x: 0, y: 0, width: side, height: side))
            view.image = Icon.image(role, "", for: .card)
            view.imageScaling = .scaleNone
            view.contentTintColor = Self.ink
            return view
        }
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = CardButton.Surface.picture.fill.cgColor
        CardButton.addShadow(to: layer)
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
        layer?.cornerRadius = PinLayout.dragCornerRadius
        let side = Icon.drawnSide(for: .card)
        for (glyph, middle) in zip(glyphs, [PinLayout.dragGripInset, bounds.midX, bounds.maxX - PinLayout.dragGripInset]) {
            glyph.frame = CGRect(x: middle - side / 2, y: (bounds.height - side) / 2, width: side, height: side)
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

/// A button of a locked pin, where the same button of an unlocked one is: it
/// appears while the pointer is over the pin. A locked pin lets every click
/// through, so each lives in a small panel of its own above the pin. They are
/// this app's capture chrome and never appear in a capture.
final class PinLockedButton: NSPanel {
    let button: CardButton
    private let handler: () -> Void

    init(_ role: Icon.Role, label: String, toolTip: String, handler: @escaping () -> Void) {
        self.handler = handler
        button = CardButton(image: Icon.image(role, label, for: .card), label: label, toolTip: toolTip, on: .picture, target: nil, action: #selector(clicked))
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

    static func unlock(_ handler: @escaping () -> Void) -> PinLockedButton {
        PinLockedButton(.pinLocked, label: String(localized: .pinUnlock), toolTip: PinControlsView.unlockTip, handler: handler)
    }

    static func close(_ handler: @escaping () -> Void) -> PinLockedButton {
        PinLockedButton(.close, label: String(localized: .commonClose), toolTip: String(localized: .commonClose), handler: handler)
    }

    /// It never takes the keyboard from anyone.
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    @objc private func clicked() { handler() }
}
