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
    /// Whether there is somewhere to upload to.
    var pinCanUpload: Bool { get }
    func pinUpload(_ panel: PinPanel)
    /// Puts the text in the picture on the clipboard.
    func pinExtractText(_ panel: PinPanel)
    /// Whether other captures are pinned too.
    var pinHasOthers: Bool { get }
    func pinCloseAll()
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

/// A capture floating above other windows at its natural point size, or as
/// large as fits when it is larger than the screen.
///
/// Unlocked, it is dragged to move it and shows its controls while the
/// pointer is on it. Locked, it cannot be moved by any means, lets clicks
/// through to what is beneath, and shows only a button to close and one to
/// unlock it while the pointer is over it.
final class PinPanel: NSPanel, NSWindowDelegate, AppearsInCaptures {
    private(set) var capture: Capture
    private(set) var model: PinModel
    private(set) var style: PinStyle
    weak var pinDelegate: PinPanelDelegate?
    private let room: PinRoom?
    private let content = PinContentView()
    private let imageView = PinImageView()
    /// The picture in its frame: `imageView`, or the glass around it.
    private var body: NSView?

    @MainActor
    init(capture: Capture, origin: CGPoint, style: PinStyle = .standard, room: PinRoom? = nil) {
        self.capture = capture
        self.style = style
        self.room = room
        model = PinModel(pointSize: capture.pointSize, origin: origin, zoom: room?.zoom(for: capture.pointSize) ?? 1)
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
        content.panel = self
        contentView = content
        wireControls()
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
    /// frames the image in place of a drawn border, but not a faded one's,
    /// which the glass would show behind; with Border off there is neither.
    @MainActor
    private func buildFrame() {
        let radius = cornerRadiusNow
        imageView.cornerRadius = radius
        imageView.showsBorder = style.border
        body?.removeFromSuperview()
        imageView.removeFromSuperview()
        imageView.frame = content.bounds
        var body: NSView = imageView
        imageView.usesSystemFrame = false
        if #available(macOS 26.0, *), style.border, model.opacity == 1 {
            imageView.usesSystemFrame = true
            body = Glass.container(cornerRadius: radius, content: imageView)
        }
        body.frame = content.bounds
        body.autoresizingMask = [.width, .height]
        body.alphaValue = model.opacity
        content.addSubview(body, positioned: .below, relativeTo: controls)
        self.body = body
    }

    /// The pin's corners: the shared floating radius, none with Rounded
    /// corners off.
    private var cornerRadiusNow: CGFloat {
        style.roundedCorners ? CornerRadius.floating(for: frame.size) : 0
    }

    /// Whether the image sits in the system glass frame (tests).
    var usesGlassFrame: Bool { body !== imageView }
    /// How solid the picture is; the buttons over it always are.
    var pictureAlpha: CGFloat { body?.alphaValue ?? 1 }
    var imageCornerRadius: CGFloat { imageView.cornerRadius }
    var drawsHairline: Bool { imageView.drawsHairline }

    /// A locked pin takes no keys, so no key can move or close it.
    override var canBecomeKey: Bool { !model.isLocked }
    override var canBecomeMain: Bool { false }

    // MARK: Hover controls

    var controls: PinControlsView { content.controls }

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

    /// Replaces the capture without reloading the image (same pixels).
    func setCapture(_ capture: Capture) {
        self.capture = capture
    }

    /// The capture changed (for example after annotating). Keeps the centre.
    func update(_ capture: Capture) {
        self.capture = capture
        let centre = CGPoint(x: frame.midX, y: frame.midY)
        let wasLocked = model.isLocked
        let opacity = model.opacity
        let zoom = room?.zoom(for: capture.pointSize) ?? 1
        model = PinModel(pointSize: capture.pointSize, origin: CGPoint(x: centre.x - capture.pointSize.width * zoom / 2,
                                                                       y: centre.y - capture.pointSize.height * zoom / 2), zoom: zoom)
        model.isLocked = wasLocked
        // Restore the opacity the user chose.
        model.setOpacity(opacity)
        apply()
        reloadImage()
    }

    private func reloadImage() {
        let image = NSImage(contentsOf: capture.fileURL)
        image?.size = capture.pointSize
        imageView.image = image
        let pixels = image?.cgImage(forProposedRect: nil, context: nil, hints: nil)
        controls.sizeReadout.isOnDark = pixels.map { PinSizeReadout.isDark($0, size: capture.pointSize) } ?? false
        invalidateShadow()
    }

    var isLocked: Bool { model.isLocked }

    func setLocked(_ locked: Bool) {
        guard locked != model.isLocked else { return }
        model.isLocked = locked
        ignoresMouseEvents = locked
        isMovable = !locked
        if locked {
            // Click-through from now on, so no mouse-exit is coming: put the
            // controls away here, and give the keyboard back.
            controls.setShown(false, animated: false)
            releaseKeyboard()
        } else {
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

    /// Where the pointer is now, for a locked pin: over it or not. Over it,
    /// its two buttons show; the pin itself looks the same either way.
    func pointerSeen(inside: Bool) {
        guard model.isLocked else { return removeUnlockButton() }
        setUnlockShown(inside)
    }

    // MARK: Unlock button

    /// The unlock button's panel, while the pin is locked and has been
    /// hovered.
    private(set) var unlockPanel: PinLockedButton?
    /// The one that closes it, on a pin with room for both.
    private(set) var closePanel: PinLockedButton?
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
            unlockPanel = .unlock { [weak self] in self?.setLocked(false) }
            if PinLayout.controls(in: frame.size).lock != nil {
                closePanel = .close { [weak self] in
                    guard let self else { return }
                    MainActor.assumeIsolated { self.pinDelegate?.pinClose(self) }
                }
            }
        }
        for panel in [unlockPanel, closePanel].compactMap({ $0 }) {
            if shown {
                panel.setFrame(panel === unlockPanel ? unlockFrame : closeFrame, display: true)
                if ScreenPresence.isEnabled, panel.parent == nil {
                    // Above the pin, and gone from the screen whenever it is.
                    addChildWindow(panel, ordered: .above)
                }
            }
            // An unseen button must not swallow clicks meant for what is beneath.
            panel.ignoresMouseEvents = !shown
            Motion.animate { panel.animator().alphaValue = shown ? 1 : 0 }
        }
    }

    private var closeFrame: CGRect {
        (PinLayout.controls(in: frame.size).close ?? .zero).offsetBy(dx: frame.minX, dy: frame.minY)
    }

    /// Takes a locked pin's buttons away: on unlocking and before it closes.
    func removeUnlockButton() {
        isUnlockShown = false
        for panel in [unlockPanel, closePanel].compactMap({ $0 }) {
            if panel.parent != nil { removeChildWindow(panel) }
            panel.orderOut(nil)
        }
        unlockPanel = nil
        closePanel = nil
    }

    private func apply() {
        if frame != model.frame {
            setFrame(model.frame, display: true)
            // A pin resized past the point where the radius fits takes the
            // radius its new size carries.
            if imageView.cornerRadius != cornerRadiusNow { MainActor.assumeIsolated { buildFrame() } }
            invalidateShadow()
        }
        controls.zoom = model.zoom
        if pictureAlpha != CGFloat(model.opacity) {
            MainActor.assumeIsolated { buildFrame() }
            invalidateShadow()
        }
    }

    // MARK: Input

    /// Fingers on a trackpad travel this far for one step of a mouse wheel.
    private static let trackpadStep: CGFloat = 40

    func setZoom(_ zoom: Double) {
        model.setZoom(zoom)
        apply()
    }

    func setOpacity(_ opacity: Double) {
        model.setOpacity(opacity)
        apply()
    }

    private func toggle(_ part: WritableKeyPath<PinStyle, Bool>) {
        var style = style
        style[keyPath: part].toggle()
        MainActor.assumeIsolated { apply(style: style) }
    }


    override func scrollWheel(with event: NSEvent) {
        // Its size stops with the fingers, not some time after them.
        guard !model.isLocked, event.momentumPhase.isEmpty, event.scrollingDeltaY != 0 else { return }
        // A wheel turned fast reports more than one line, and is one step still.
        let steps = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY / Self.trackpadStep : event.scrollingDeltaY > 0 ? 1 : -1
        model.scroll(steps: steps)
        apply()
    }

    override func keyDown(with event: NSEvent) {
        guard !model.isLocked else { return }
        if event.modifierFlags.isDisjoint(with: [.command, .control, .option]),
           let opacity = PinModel.menuOpacities.first(where: { Self.key(forOpacity: $0) == event.charactersIgnoringModifiers }) {
            return setOpacity(opacity)
        }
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
        return MainActor.assumeIsolated {
            switch key {
            case "+", "=": model.zoomIn(); apply()
            case "-", "_": model.zoomOut(); apply()
            case "0": actualSize()
            case "l": setLocked(true)
            case "c": pinDelegate?.pinCopy(self)
            case "e": pinDelegate?.pinAnnotate(self)
            case "s": pinDelegate?.pinSave(self)
            case "u" where pinDelegate?.pinCanUpload == true: pinDelegate?.pinUpload(self)
            case "w": pinDelegate?.pinClose(self)
            default: return super.performKeyEquivalent(with: event)
            }
            return true
        }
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

    /// The key that sets an opacity: "2", "5", and "0" for all of it.
    private static func key(forOpacity opacity: Double) -> String { String(Int((opacity * 10).rounded()) % 10) }

    @MainActor
    func contextMenu() -> NSMenu {
        let menu = NSMenu()
        func add(_ title: String, _ key: String = "", modifiers: NSEvent.ModifierFlags = .command, checked: Bool = false, _ handler: @escaping (PinPanel) -> Void) {
            menu.addItem(ActionMenuItem(title: title, checked: checked, key: key, modifiers: modifiers) { [weak self] in self.map(handler) })
        }
        add(String(localized: .commonClose), "w") { $0.pinDelegate?.pinClose($0) }
        if pinDelegate?.pinHasOthers == true { add(String(localized: .cardCloseAll)) { $0.pinDelegate?.pinCloseAll() } }
        menu.addItem(.separator())
        add(String(localized: .commonOpenAnnotationTool), "e") { $0.pinDelegate?.pinAnnotate($0) }
        add(String(localized: .pinCopyToClipboard), "c") { $0.pinDelegate?.pinCopy($0) }
        if pinDelegate?.pinCanUpload == true { add(String(localized: .afterCaptureUploadToCloud), "u") { $0.pinDelegate?.pinUpload($0) } }
        add(String(localized: .pinExtractText)) { $0.pinDelegate?.pinExtractText($0) }
        add(String(localized: .commonSaveAs), "s") { $0.pinDelegate?.pinSave($0) }
        menu.addItem(.separator())
        add(String(localized: .pinLock), "l") { $0.setLocked(true) }
        menu.addItem(.separator())
        menu.addHeading(String(localized: .mainMenuZoom))
        for zoom in PinModel.menuZooms { add(PinSizeReadout.text(zoom: zoom), zoom == 1 ? "0" : "") { $0.setZoom(zoom) } }
        menu.addItem(.separator())
        menu.addHeading(String(localized: .pinOpacity))
        for opacity in PinModel.menuOpacities {
            add(PinSizeReadout.text(zoom: opacity), Self.key(forOpacity: opacity), modifiers: []) { $0.setOpacity(opacity) }
        }
        menu.addItem(.separator())
        // Of this pin; Settings has them for every pin.
        add(String(localized: .commonShadow), checked: style.shadow) { $0.toggle(\.shadow) }
        add(String(localized: .pinRoundedCorners), checked: style.roundedCorners) { $0.toggle(\.roundedCorners) }
        add(String(localized: .settingsAdvancedBorder), checked: style.border) { $0.toggle(\.border) }
        return menu
    }
}

/// All of a pin: the picture in its frame, and the controls over it, which
/// stay solid when the picture is faded. Dragging it moves the panel.
final class PinContentView: NSView {
    weak var panel: PinPanel?
    /// Close, size, lock and the drag handle, shown while the pointer is on
    /// the pin.
    let controls = PinControlsView()
    private var tracking: NSTrackingArea?

    override init(frame: NSRect) {
        super.init(frame: frame)
        controls.frame = bounds
        controls.autoresizingMask = [.width, .height]
        addSubview(controls)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// A control, or the pin as a whole.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let place = superview.map { convert(point, from: $0) } ?? point
        return controls.hitTest(place) ?? (bounds.contains(place) ? self : nil)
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

    override var mouseDownCanMoveWindow: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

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

/// The picture with rounded corners and, where the system draws no frame, a
/// hairline border.
final class PinImageView: NSView {
    var image: NSImage? { didSet { layer?.contents = image } }
    /// On macOS 26 the pin sits in a glass frame and draws no border itself.
    var usesSystemFrame = false { didSet { updateBorder() } }
    /// Border off in Settings: no hairline at all.
    var showsBorder = true { didSet { updateBorder() } }
    var cornerRadius: CGFloat = CornerRadius.floating { didSet { layer?.cornerRadius = cornerRadius } }

    var drawsHairline: Bool { showsBorder && !usesSystemFrame }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = cornerRadius
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.contentsGravity = .resize
        layer?.borderWidth = 1
        updateBorder()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private func updateBorder() {
        layer?.borderWidth = drawsHairline ? 1 : 0
        layer?.borderColor = NSColor.separatorColor.cgColor
    }
}
