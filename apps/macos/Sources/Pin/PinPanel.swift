import AppKit

/// What a pin asks its controller to do.
@MainActor
protocol PinPanelDelegate: AnyObject {
    func pinCopy(_ panel: PinPanel)
    func pinSave(_ panel: PinPanel)
    func pinAnnotate(_ panel: PinPanel)
    func pinClose(_ panel: PinPanel)
    /// A copy of the file with its readable name, for dragging out.
    func pinDragFileURL(_ panel: PinPanel) -> URL?
    func pinDragEnded(_ panel: PinPanel, operation: NSDragOperation)
    /// The pin was locked or unlocked.
    func pinLockChanged(_ panel: PinPanel)
}

/// How pins look (Settings → Advanced → Pinned screenshots).
struct PinStyle: Equatable {
    var roundedCorners = true
    var shadow = true
    var border = true

    static let standard = PinStyle()
}

extension PinStyle {
    init(settings: AppSettings) {
        self.init(roundedCorners: settings.pinRoundedCorners, shadow: settings.pinShadow, border: settings.pinBorder)
    }
}

/// A capture floating above other windows at its natural point size.
///
/// Unlocked, it is dragged to move it and shows its controls while the
/// pointer is on it. Locked, it cannot be moved by any means, lets clicks
/// through to what is beneath, and hides while the pointer is over it; it is
/// unlocked from the menu bar menu.
final class PinPanel: NSPanel, NSWindowDelegate, AppearsInCaptures {
    private(set) var capture: Capture
    private(set) var model: PinModel
    private(set) var style: PinStyle
    weak var pinDelegate: PinPanelDelegate?
    private let imageView = PinImageView()

    @MainActor
    init(capture: Capture, origin: CGPoint, style: PinStyle = .standard) {
        self.capture = capture
        self.style = style
        model = PinModel(pointSize: capture.pointSize, origin: origin)
        super.init(contentRect: model.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = style.shadow
        isMovableByWindowBackground = true
        becomesKeyOnlyIfNeeded = false
        animationBehavior = .none
        // The app is a menu bar agent and rarely active; without this no
        // tooltip on a pin would ever show.
        allowsToolTipsWhenApplicationIsInactive = true
        delegate = self
        imageView.panel = self
        wireControls()
        imageView.frame = CGRect(origin: .zero, size: model.frame.size)
        imageView.autoresizingMask = [.width, .height]
        buildFrame()
        reloadImage()
    }

    /// Applies a new look at once.
    @MainActor
    func apply(style: PinStyle) {
        guard style != self.style else { return }
        self.style = style
        hasShadow = style.shadow
        buildFrame()
        invalidateShadow()
    }

    /// The image's corners and edge. On macOS 26 the system glass edge
    /// frames the image in place of a drawn border; with Border off there is
    /// neither.
    @MainActor
    private func buildFrame() {
        let radius = cornerRadiusNow
        imageView.cornerRadius = radius
        imageView.showsBorder = style.border
        imageView.removeFromSuperview()
        imageView.frame = CGRect(origin: .zero, size: frame.size)
        if #available(macOS 26.0, *), style.border {
            imageView.usesSystemFrame = true
            contentView = Glass.container(cornerRadius: radius, content: imageView)
        } else {
            imageView.usesSystemFrame = false
            contentView = imageView
        }
    }

    /// The pin's corners: the shared floating radius, none with Rounded
    /// corners off.
    private var cornerRadiusNow: CGFloat {
        style.roundedCorners ? CornerRadius.floating(for: frame.size) : 0
    }

    /// Whether the image sits in the system glass frame (tests).
    var usesGlassFrame: Bool { contentView !== imageView }
    var imageCornerRadius: CGFloat { imageView.cornerRadius }
    var drawsHairline: Bool { imageView.drawsHairline }

    /// A locked pin takes no keys, so no key can move or close it.
    override var canBecomeKey: Bool { !model.isLocked }
    override var canBecomeMain: Bool { false }

    // MARK: Hover controls

    var controls: PinControlsView { imageView.controls }

    @MainActor
    private func wireControls() {
        controls.onClose = { [weak self] in
            guard let self else { return }
            MainActor.assumeIsolated { self.pinDelegate?.pinClose(self) }
        }
        controls.onLock = { [weak self] in self?.setLocked(true) }
        controls.onActualSize = { [weak self] in self?.actualSize() }
        controls.dragHandle.fileURL = { [weak self] in
            guard let self else { return nil }
            return MainActor.assumeIsolated { self.pinDelegate?.pinDragFileURL(self) }
        }
        controls.dragHandle.dragImage = { [weak self] in self?.imageView.image }
        controls.dragHandle.onDragEnded = { [weak self] operation in
            guard let self else { return }
            MainActor.assumeIsolated { self.pinDelegate?.pinDragEnded(self, operation: operation) }
        }
        controls.zoom = model.zoom
    }

    /// Whether the pointer is on the pin (as last reported).
    private(set) var isPointerInside = false

    /// The pointer came onto or left the pin. The controls show only on an
    /// unlocked pin.
    func pointerChanged(inside: Bool, animated: Bool = true) {
        isPointerInside = inside
        controls.setShown(inside && !model.isLocked, animated: animated)
    }

    /// Back to the capture's own size, around the centre.
    func actualSize() {
        guard !model.isLocked else { return }
        model.actualSize()
        apply()
    }

    /// The capture changed (for example after annotating). Keeps the centre.
    @MainActor
    /// Replaces the capture without reloading the image (same pixels).
    func setCapture(_ capture: Capture) {
        self.capture = capture
    }

    func update(_ capture: Capture) {
        self.capture = capture
        let centre = CGPoint(x: frame.midX, y: frame.midY)
        let wasLocked = model.isLocked
        let opacity = model.opacity
        model = PinModel(pointSize: capture.pointSize,
                         origin: CGPoint(x: centre.x - capture.pointSize.width / 2, y: centre.y - capture.pointSize.height / 2))
        model.isLocked = wasLocked
        // Restore the opacity the user chose.
        model.scroll(deltaY: CGFloat((opacity - 1) * 100))
        apply()
        reloadImage()
    }

    private func reloadImage() {
        let image = NSImage(contentsOf: capture.fileURL)
        image?.size = capture.pointSize
        imageView.image = image
        invalidateShadow()
    }

    var isLocked: Bool { model.isLocked }

    func setLocked(_ locked: Bool) {
        guard locked != model.isLocked else { return }
        model.isLocked = locked
        ignoresMouseEvents = locked
        isMovable = !locked
        imageView.isLocked = locked
        if locked {
            // Click-through from now on, so no mouse-exit is coming: put the
            // controls away here, and give the keyboard back.
            controls.setShown(false, animated: false)
            releaseKeyboard()
            isArmedToHide = false
        } else {
            setHiddenUnderPointer(false)
            removeUnlockButton()
        }
        MainActor.assumeIsolated { pinDelegate?.pinLockChanged(self) }
    }

    /// Gives the keyboard back without closing: a non-activating panel
    /// drops key status when ordered out, and ordering it straight back in
    /// keeps it on screen without making it key.
    private func releaseKeyboard() {
        guard isKeyWindow else { return }
        orderOut(nil)
        ScreenPresence.orderFront(self)
    }

    /// Whether a locked pin is hidden because the pointer is over it.
    private(set) var isHiddenUnderPointer = false
    /// A pin is locked with the pointer on it (on its lock button, or its
    /// menu). It starts hiding only once the pointer has been away, so
    /// locking does not look like closing.
    private var isArmedToHide = false

    /// Where the pointer is now, for a locked pin: over it or not. Over it,
    /// the pin hides and its unlock button shows.
    func pointerSeen(inside: Bool) {
        guard model.isLocked else {
            setHiddenUnderPointer(false)
            removeUnlockButton()
            return
        }
        if !inside { isArmedToHide = true }
        setHiddenUnderPointer(inside && isArmedToHide)
        setUnlockShown(inside)
    }

    // MARK: Unlock button

    /// The unlock button's panel, while the pin is locked and has been
    /// hovered.
    private(set) var unlockPanel: PinUnlockPanel?
    /// Whether the unlock button is showing (or fading in).
    private(set) var isUnlockShown = false

    /// Where the unlock button sits, in screen coordinates: where the lock
    /// button was, or centred on a pin too small to have had one.
    var unlockFrame: CGRect {
        let side = PinLayout.buttonDiameter
        if let lock = PinLayout.controls(in: frame.size).lock {
            return lock.offsetBy(dx: frame.minX, dy: frame.minY)
        }
        return CGRect(x: (frame.midX - side / 2).rounded(), y: (frame.midY - side / 2).rounded(), width: side, height: side)
    }

    /// The area in which the pointer counts as over the pin: the pin, and
    /// its unlock button where that reaches past a tiny pin.
    var hoverRegion: CGRect {
        isUnlockShown ? frame.union(unlockFrame) : frame
    }

    private func setUnlockShown(_ shown: Bool) {
        guard shown != isUnlockShown else { return }
        isUnlockShown = shown
        if shown, unlockPanel == nil {
            let panel = PinUnlockPanel()
            panel.onUnlock = { [weak self] in self?.setLocked(false) }
            unlockPanel = panel
        }
        guard let unlockPanel else { return }
        if shown {
            unlockPanel.setFrame(unlockFrame, display: true)
            if ScreenPresence.isEnabled, unlockPanel.parent == nil {
                // Above the pin, and gone from the screen whenever it is.
                addChildWindow(unlockPanel, ordered: .above)
            }
        }
        // An unseen button must not swallow clicks meant for what is beneath.
        unlockPanel.ignoresMouseEvents = !shown
        Motion.animate { unlockPanel.animator().alphaValue = shown ? 1 : 0 }
    }

    /// Takes the unlock button away: on unlocking and before the pin closes.
    func removeUnlockButton() {
        isUnlockShown = false
        guard let unlockPanel else { return }
        if unlockPanel.parent != nil { removeChildWindow(unlockPanel) }
        unlockPanel.orderOut(nil)
        self.unlockPanel = nil
    }

    /// Hides a locked pin while the pointer is over it, so what is beneath
    /// can be seen and clicked, and shows it again afterwards.
    func setHiddenUnderPointer(_ hidden: Bool) {
        let hidden = hidden && model.isLocked
        guard hidden != isHiddenUnderPointer else { return }
        isHiddenUnderPointer = hidden
        Motion.animate { animator().alphaValue = shownAlpha }
    }

    /// The opacity the pin should have now.
    var shownAlpha: CGFloat { isHiddenUnderPointer ? 0 : CGFloat(model.opacity) }

    private func apply() {
        alphaValue = shownAlpha
        if frame != model.frame {
            setFrame(model.frame, display: true)
            // A pin resized past the point where the radius fits takes the
            // radius its new size carries.
            if imageView.cornerRadius != cornerRadiusNow { MainActor.assumeIsolated { buildFrame() } }
            invalidateShadow()
        }
        controls.zoom = model.zoom
    }

    // MARK: Input

    override func scrollWheel(with event: NSEvent) {
        guard !model.isLocked else { return }
        // Line-based mouse wheels report small deltas; scale them like a trackpad.
        let delta = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY : event.scrollingDeltaY * 10
        model.scroll(deltaY: delta)
        apply()
    }

    override func keyDown(with event: NSEvent) {
        guard !model.isLocked else { return }
        let step: CGFloat = event.modifierFlags.contains(.shift) ? 10 : 1
        switch event.keyCode {
        case 123: model.nudge(dx: -step, dy: 0)       // left
        case 124: model.nudge(dx: step, dy: 0)        // right
        case 125: model.nudge(dx: 0, dy: -step)       // down
        case 126: model.nudge(dx: 0, dy: step)        // up
        case 53: MainActor.assumeIsolated { pinDelegate?.pinClose(self) }; return   // Esc
        default: super.keyDown(with: event); return
        }
        apply()
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard !model.isLocked else { return super.performKeyEquivalent(with: event) }
        guard event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting(.shift) == .command,
              let key = event.charactersIgnoringModifiers else {
            return super.performKeyEquivalent(with: event)
        }
        switch key {
        case "+", "=": model.zoomIn()
        case "-", "_": model.zoomOut()
        case "c": MainActor.assumeIsolated { pinDelegate?.pinCopy(self) }; return true
        case "s": MainActor.assumeIsolated { pinDelegate?.pinSave(self) }; return true
        case "w": MainActor.assumeIsolated { pinDelegate?.pinClose(self) }; return true
        default: return super.performKeyEquivalent(with: event)
        }
        apply()
        return true
    }

    override func cancelOperation(_ sender: Any?) {
        guard !model.isLocked else { return }
        MainActor.assumeIsolated { pinDelegate?.pinClose(self) }
    }

    func windowDidMove(_ notification: Notification) {
        guard !model.isLocked else {
            // Nothing moves a locked pin; if something did, put it back.
            if frame.origin != model.frame.origin { setFrameOrigin(model.frame.origin) }
            return
        }
        model.move(to: frame.origin)
    }

    // MARK: Menu

    @MainActor
    func contextMenu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(withTitle: "Copy", action: #selector(menuCopy), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Save", action: #selector(menuSave), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Annotate", action: #selector(menuAnnotate), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Lock", action: #selector(menuLock), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Close", action: #selector(menuClose), keyEquivalent: "").target = self
        return menu
    }

    @objc private func menuCopy() { MainActor.assumeIsolated { pinDelegate?.pinCopy(self) } }
    @objc private func menuSave() { MainActor.assumeIsolated { pinDelegate?.pinSave(self) } }
    @objc private func menuAnnotate() { MainActor.assumeIsolated { pinDelegate?.pinAnnotate(self) } }
    @objc private func menuLock() { setLocked(true) }
    @objc private func menuClose() { MainActor.assumeIsolated { pinDelegate?.pinClose(self) } }
}

/// The image with rounded corners and a hairline border. Dragging anywhere
/// moves the panel.
final class PinImageView: NSView {
    weak var panel: PinPanel?
    var image: NSImage? { didSet { layer?.contents = image } }
    var isLocked = false { didSet { updateBorder() } }
    /// On macOS 26 the pin sits in a glass frame and draws no border itself.
    var usesSystemFrame = false { didSet { updateBorder() } }
    /// Border off in Settings: no hairline at all.
    var showsBorder = true { didSet { updateBorder() } }
    var cornerRadius: CGFloat = CornerRadius.floating { didSet { layer?.cornerRadius = cornerRadius } }
    /// Close, size, lock and the drag handle, shown while the pointer is on
    /// the pin. Inside this view because the panel rebuilds its content view
    /// when the look changes.
    let controls = PinControlsView()
    private var tracking: NSTrackingArea?

    var drawsHairline: Bool { showsBorder && !usesSystemFrame }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = cornerRadius
        layer?.masksToBounds = true
        layer?.contentsGravity = .resize
        layer?.borderWidth = 1
        updateBorder()
        controls.frame = bounds
        controls.autoresizingMask = [.width, .height]
        addSubview(controls)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        // The app is rarely active, so the area must work when it is not.
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) {
        panel?.pointerChanged(inside: true)
    }

    override func mouseExited(with event: NSEvent) {
        panel?.pointerChanged(inside: false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var mouseDownCanMoveWindow: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private func updateBorder() {
        layer?.borderWidth = drawsHairline ? 1 : 0
        layer?.borderColor = NSColor.separatorColor.withAlphaComponent(isLocked ? 0.3 : 1).cgColor
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeKey()
        super.mouseDown(with: event)
    }

    override func rightMouseDown(with event: NSEvent) {
        guard let panel else { return }
        NSMenu.popUpContextMenu(panel.contextMenu(), with: event, for: self)
    }

    override func otherMouseDown(with event: NSEvent) {
        guard event.buttonNumber == 2, let panel else { return super.otherMouseDown(with: event) }
        MainActor.assumeIsolated { panel.pinDelegate?.pinClose(panel) }
    }
}
