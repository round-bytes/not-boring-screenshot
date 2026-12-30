import AppKit
import QuartzCore

@MainActor
protocol CanvasViewDelegate: AnyObject {
    /// The document, selection, tool or style may have changed.
    func canvasDidChange(_ canvas: CanvasView)
    func canvas(_ canvas: CanvasView, beginTextEdit request: TextEditRequest)
    /// Zoom or pan changed (text editing follows it).
    func canvasViewportDidChange(_ canvas: CanvasView)
    /// A key the canvas does not handle itself: true when it ran an editor
    /// shortcut (Settings → Shortcuts).
    func canvas(_ canvas: CanvasView, handleShortcut event: NSEvent) -> Bool
    /// Pictures were dropped on the canvas, at `point` of the image.
    func canvas(_ canvas: CanvasView, dropped pictures: [URL], at point: FfiPoint)
}

/// The editing surface. Shows the base image in a GPU-scaled layer (the
/// capture as decoded, or the core's stage image: canvas, background,
/// turned or flipped capture), masks it where redactions replace it, and
/// shows the core's overlay for the visible part on top. The viewport spans
/// the core's frame rectangle. Forwards pointer and key events to the core;
/// never decides what a click means and never draws an annotation itself.
@MainActor
final class CanvasView: NSView {
    let editor: Editor
    let decoded: ImageCodec.Decoded
    weak var delegate: CanvasViewDelegate?

    private(set) var viewport: ViewportMath?
    /// False while an export holds the session: events are ignored and the
    /// overlay is not re-rendered, so the main thread never waits on it.
    var isInteractionEnabled = true {
        didSet { if isInteractionEnabled, !oldValue { refresh() } }
    }
    /// Asked before a click is passed to the core; true swallows the click
    /// (it ended an in-place text edit instead).
    var shouldInterceptPointer: (() -> Bool)?

    private let checkerLayer = CALayer()
    /// The canvas fill where the frame reaches past what the base layer
    /// covers: a crop frame dragged past the capture.
    private let fillBand = CAShapeLayer()
    private let baseLayer = CALayer()
    private let baseMask = CAShapeLayer()
    private let overlayLayer = CALayer()
    private let overlay = OverlayBuffer()
    private let baseImage: CGImage?
    /// The core's stage image and the revision it was drawn for.
    private var stageImage: (revision: UInt64, image: CGImage)?
    /// True after Fit (opening, the zoom menu, ⌘0) until the user zooms or
    /// pans: when the stage grows or shrinks the view fits it again.
    private(set) var followsFit = false

    /// True when the base layer shows the capture as decoded, false when it
    /// shows the core's stage image.
    var showsCaptureImage: Bool {
        guard let contents = baseLayer.contents else { return false }
        return (contents as CFTypeRef) === (baseImage as CFTypeRef?)
    }

    /// The base layer's frame in view points (tests).
    var baseLayerFrame: CGRect { baseLayer.frame }

    /// Whether the canvas fill shows past the base layer, and its colour
    /// (tests).
    var showsFillBand: Bool { !fillBand.isHidden }
    var fillBandColor: CGColor? { fillBand.fillColor }

    /// The base layer's mask: filled where the base shows, holes where a
    /// redaction replaces it. In base-layer points.
    var baseMaskPath: CGPath? { baseMask.path }

    private var spaceHeld = false
    private var panAnchor: CGPoint?
    private var pointerIsDown = false

    init(editor: Editor, decoded: ImageCodec.Decoded) {
        self.editor = editor
        self.decoded = decoded
        baseImage = ImageCodec.makeImage(rgba: decoded.rgba, width: decoded.width, height: decoded.height,
                                         colorSpace: decoded.colorSpace)
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        checkerLayer.backgroundColor = Self.checkerColor()
        // A thin shadow around the image on the plain backdrop.
        checkerLayer.shadowColor = NSColor.black.cgColor
        checkerLayer.shadowOpacity = 0.25
        checkerLayer.shadowRadius = 2
        checkerLayer.shadowOffset = .zero
        baseLayer.contents = baseImage
        baseLayer.minificationFilter = .trilinear
        baseMask.fillRule = .evenOdd
        baseMask.fillColor = NSColor.black.cgColor
        baseLayer.mask = baseMask
        fillBand.fillRule = .evenOdd
        fillBand.isHidden = true
        overlayLayer.magnificationFilter = .linear
        for l in [checkerLayer, fillBand, baseLayer, overlayLayer] {
            l.actions = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull(), "frame": NSNull(), "shadowPath": NSNull()]
        }
        for l in [baseMask, fillBand] {
            l.actions = ["path": NSNull(), "bounds": NSNull(), "position": NSNull(), "fillColor": NSNull(), "hidden": NSNull()]
        }
        // The layers go on the view's own backing layer. With a layer of our
        // own from `makeBackingLayer`, AppKit never calls `updateLayer`, and
        // the canvas stays blank.
        for l in [checkerLayer, fillBand, baseLayer, overlayLayer] { layer?.addSublayer(l) }
        registerForDraggedTypes([.fileURL, .png, .tiff])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override var wantsUpdateLayer: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }


    // MARK: Viewport

    var backingScale: CGFloat { window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2 }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        guard newSize.width > 0, newSize.height > 0 else { return }
        if viewport == nil {
            showOpening()
        } else if followsFit {
            fitToWindow()
        } else {
            viewport?.resize(to: newSize)
            viewportChanged()
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        editor.setChromeScale(pxPerPoint: Float(backingScale))
        refresh()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        editor.setChromeScale(pxPerPoint: Float(backingScale))
        checkerLayer.backgroundColor = Self.checkerColor()
        refresh()
    }

    /// What an editor opens on: the whole, or the start of a very long capture.
    func showOpening() {
        guard bounds.width > 0, bounds.height > 0 else { return }
        let opening = ViewportMath.opening(content: frameRect, scale: decoded.scale, viewSize: bounds.size)
        viewport = opening
        followsFit = opening == ViewportMath.fit(content: opening.content, scale: decoded.scale, viewSize: bounds.size)
        viewportChanged()
    }

    func fitToWindow() {
        guard bounds.width > 0, bounds.height > 0 else { return }
        viewport = ViewportMath.fit(content: frameRect, scale: decoded.scale, viewSize: bounds.size)
        followsFit = true
        viewportChanged()
    }

    /// What the view shows, in the capture's pixels: the capture, or the
    /// stage's frame (its origin may be negative).
    var frameRect: CGRect {
        let r = editor.frameRect()
        let rect = CGRect(x: CGFloat(r.x), y: CGFloat(r.y), width: CGFloat(r.w), height: CGFloat(r.h))
        guard rect.width > 0, rect.height > 0 else { return CGRect(x: 0, y: 0, width: decoded.width, height: decoded.height) }
        return rect
    }

    /// What the base layer covers, in the capture's pixels: the capture
    /// when the stage is cut from it, else the frame.
    var stageRect: CGRect {
        let r = editor.stageRect()
        let rect = CGRect(x: CGFloat(r.x), y: CGFloat(r.y), width: CGFloat(r.w), height: CGFloat(r.h))
        guard rect.width > 0, rect.height > 0 else { return CGRect(x: 0, y: 0, width: decoded.width, height: decoded.height) }
        return rect
    }

    /// Follows a change of the frame: fitted again while the view follows
    /// Fit and no drag is under way, else the capture stays put on screen.
    private func followFrame() {
        // While an export holds the session the core is not asked.
        guard isInteractionEnabled, var vm = viewport else { return }
        let frame = frameRect
        guard frame != vm.content else { return }
        if followsFit, !pointerIsDown {
            fitToWindow()
        } else {
            vm.setContent(frame)
            viewport = vm
            delegate?.canvasViewportDidChange(self)
        }
    }

    func zoomToActualSize() {
        guard var vm = viewport else { return }
        followsFit = false
        vm.setZoom(vm.actualSizeZoom, around: CGPoint(x: bounds.midX, y: bounds.midY))
        viewport = vm
        viewportChanged()
    }

    /// The zoom as a percentage of the capture's real size.
    var zoomPercent: Int {
        guard let vm = viewport, vm.actualSizeZoom > 0 else { return 100 }
        return Int((vm.zoom / vm.actualSizeZoom * 100).rounded())
    }

    /// Zooms to `percent` of the real size, about the middle of the view.
    func zoom(toPercent percent: Int) {
        guard var vm = viewport else { return }
        followsFit = false
        vm.setZoom(vm.actualSizeZoom * CGFloat(percent) / 100, around: CGPoint(x: bounds.midX, y: bounds.midY))
        viewport = vm
        viewportChanged()
    }

    func zoom(by factor: CGFloat, around point: CGPoint? = nil) {
        guard var vm = viewport else { return }
        followsFit = false
        vm.zoom(by: factor, around: point ?? CGPoint(x: bounds.midX, y: bounds.midY))
        viewport = vm
        viewportChanged()
    }

    private func viewportChanged() {
        refresh()
        delegate?.canvasViewportDidChange(self)
    }

    /// Re-renders the overlay at the next display refresh, after following
    /// a change of the frame.
    func refresh() {
        followFrame()
        needsDisplay = true
    }

    // MARK: Layers

    override func updateLayer() {
        followFrame()
        guard let vm = viewport, isInteractionEnabled else { return }
        // Handles are 8 points on this display, whatever the capture's scale.
        editor.setChromeScale(pxPerPoint: Float(backingScale))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        // The plain backdrop behind the image: white, or dark grey when dark;
        // near-black while cropping.
        if editor.tool() == .crop {
            layer?.backgroundColor = Self.cropBackdrop
        } else {
            effectiveAppearance.performAsCurrentDrawingAppearance {
                layer?.backgroundColor = Self.backdrop.cgColor
            }
        }
        // The capture as decoded, or the core's stage image.
        let content = stageRect
        if editor.showsCapture() {
            if !showsCaptureImage { baseLayer.contents = baseImage }
        } else {
            if let image = currentStageImage() { baseLayer.contents = image }
        }
        let baseFrame = vm.viewRect(fromImage: content)
        let frame = vm.viewRect(fromImage: vm.content)
        checkerLayer.frame = frame
        checkerLayer.shadowPath = CGPath(rect: checkerLayer.bounds, transform: nil)
        baseLayer.frame = baseFrame
        // The canvas fill past the capture, while a crop frame reaches there.
        fillBand.isHidden = baseFrame.contains(frame)
        if !fillBand.isHidden {
            fillBand.frame = frame
            let band = CGMutablePath()
            band.addRect(fillBand.bounds)
            band.addRect(baseFrame.offsetBy(dx: -frame.minX, dy: -frame.minY))
            fillBand.path = band
            fillBand.fillColor = EditorPalette.color(editor.stage().canvasFill).cgColor
        }
        let pixelsPerImagePixel = vm.zoom * backingScale
        baseLayer.magnificationFilter = vm.zoom >= 2 * vm.actualSizeZoom ? .nearest : .linear
        baseLayer.minificationFilter = pixelsPerImagePixel < 1 ? .trilinear : .linear

        // Hide the base wherever blur or pixelate replaces it.
        baseMask.frame = baseLayer.bounds
        let path = CGMutablePath()
        path.addRect(baseLayer.bounds)
        for r in editor.baseMaskRects() {
            path.addRect(CGRect(x: (CGFloat(r.x) - content.minX) * vm.zoom, y: (CGFloat(r.y) - content.minY) * vm.zoom,
                                width: CGFloat(r.w) * vm.zoom, height: CGFloat(r.h) * vm.zoom))
        }
        baseMask.path = path

        // With a selection the overlay reaches past the canvas, so handles on
        // its edge are whole. The core draws nothing else out there.
        let area = vm.overlayArea(wholeView: editor.selection() != nil, backingScale: backingScale)
        overlayLayer.frame = area.frame
        overlayLayer.contents = overlay.render(editor: editor, source: area.source, width: area.width, height: area.height,
                                               colorSpace: decoded.colorSpace)
    }

    /// The stage image for the core's current stage revision, drawn when the
    /// revision changes; the previous image stays up if drawing fails.
    private func currentStageImage() -> CGImage? {
        let revision = editor.stageRevision()
        if let stageImage, stageImage.revision == revision { return stageImage.image }
        let size = editor.stageSize()
        let (width, height) = (Int(size.width), Int(size.height))
        guard width > 0, height > 0 else { return stageImage?.image }
        var data = Data(count: width * height * 4)
        do {
            try editorRenderStage(editor: editor, out: &data)
        } catch {
            return stageImage?.image
        }
        guard let image = ImageCodec.makeImage(rgba: data, width: width, height: height, colorSpace: decoded.colorSpace) else {
            return stageImage?.image
        }
        stageImage = (revision, image)
        return image
    }

    /// The plain backdrop round the image.
    static let backdrop = NSColor(name: nil) { $0.isDark ? NSColor(srgbRed: 0.133, green: 0.141, blue: 0.137, alpha: 1) : .textBackgroundColor }
    /// The backdrop in crop mode: #141414.
    static let cropBackdrop = CGColor(srgbRed: 20 / 255, green: 20 / 255, blue: 20 / 255, alpha: 1)

    /// A light and dark grey checkerboard, 8 points per square.
    private static func checkerColor() -> CGColor {
        let side: CGFloat = 8
        let image = NSImage(size: NSSize(width: side * 2, height: side * 2), flipped: false) { rect in
            NSColor(white: 0.92, alpha: 1).setFill()
            rect.fill()
            NSColor(white: 0.78, alpha: 1).setFill()
            NSRect(x: 0, y: 0, width: side, height: side).fill()
            NSRect(x: side, y: side, width: side, height: side).fill()
            return true
        }
        return NSColor(patternImage: image).cgColor
    }

    // MARK: Dropped pictures

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        accepts(sender) ? .copy : []
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard accepts(sender), let vm = viewport else { return false }
        let pictures = Self.pictures(on: sender.draggingPasteboard)
        guard !pictures.isEmpty else { return false }
        let p = vm.imagePoint(fromView: convert(sender.draggingLocation, from: nil))
        delegate?.canvas(self, dropped: pictures, at: FfiPoint(x: Float(p.x), y: Float(p.y)))
        return true
    }

    /// Not while cropping or exporting, and not the screenshot dragged out of
    /// this same window.
    private func accepts(_ sender: NSDraggingInfo) -> Bool {
        let ownDrag = (sender.draggingSource as? NSView)?.window.map { $0 === window } ?? false
        return isInteractionEnabled && editor.tool() != .crop && !ownDrag && Self.hasPicture(sender.draggingPasteboard)
    }

    private static func pictureFiles(on pasteboard: NSPasteboard) -> [URL] {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [
            .urlReadingFileURLsOnly: true,
            .urlReadingContentsConformToTypes: AddScreenshot.fileTypes.map(\.identifier),
        ]
        return pasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL] ?? []
    }

    static func hasPicture(_ pasteboard: NSPasteboard) -> Bool {
        !pictureFiles(on: pasteboard).isEmpty || pasteboard.availableType(from: [.png, .tiff]) != nil
    }

    /// The pictures on `pasteboard`: its picture files or, without any, the
    /// picture it holds, written to a temporary file.
    static func pictures(on pasteboard: NSPasteboard) -> [URL] {
        let files = pictureFiles(on: pasteboard)
        if !files.isEmpty { return files }
        guard let type = pasteboard.availableType(from: [.png, .tiff]), let data = pasteboard.data(forType: type) else { return [] }
        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent("dropped-\(UUID().uuidString).\(type == .png ? "png" : "tiff")")
        return (try? data.write(to: file)) == nil ? [] : [file]
    }

    // MARK: Events

    private func imagePoint(_ event: NSEvent) -> FfiPoint? {
        guard let vm = viewport else { return nil }
        let p = vm.imagePoint(fromView: convert(event.locationInWindow, from: nil))
        return FfiPoint(x: Float(p.x), y: Float(p.y))
    }

    private var zoomValue: Float { Float(viewport?.zoom ?? 1) }

    private static func modifiers(_ event: NSEvent) -> Modifiers {
        let flags = event.modifierFlags
        return Modifiers(shift: flags.contains(.shift), option: flags.contains(.option), command: flags.contains(.command))
    }

    /// Acts on what the core returned.
    func handle(_ event: EditorEvent) {
        switch event {
        case .none:
            break
        case .changed:
            refresh()
            delegate?.canvasDidChange(self)
        case .beginTextEdit(let request):
            refresh()
            delegate?.canvasDidChange(self)
            delegate?.canvas(self, beginTextEdit: request)
        }
    }

    override func mouseDown(with event: NSEvent) {
        if shouldInterceptPointer?() == true { return }
        window?.makeFirstResponder(self)
        guard isInteractionEnabled else { return }
        if spaceHeld {
            panAnchor = convert(event.locationInWindow, from: nil)
            NSCursor.closedHand.set()
            return
        }
        guard let p = imagePoint(event) else { return }
        pointerIsDown = true
        handle(editor.pointerDown(p: p, m: Self.modifiers(event), zoom: zoomValue, clickCount: UInt32(max(event.clickCount, 1))))
    }

    override func mouseDragged(with event: NSEvent) {
        guard isInteractionEnabled else { return }
        if let anchor = panAnchor {
            let here = convert(event.locationInWindow, from: nil)
            followsFit = false
            viewport?.pan(byView: CGSize(width: here.x - anchor.x, height: here.y - anchor.y))
            panAnchor = here
            viewportChanged()
            return
        }
        guard pointerIsDown, let p = imagePoint(event) else { return }
        handle(editor.pointerDrag(p: p, m: Self.modifiers(event), zoom: zoomValue))
    }

    override func mouseUp(with event: NSEvent) {
        if panAnchor != nil {
            panAnchor = nil
            updateCursor(event)
            return
        }
        guard isInteractionEnabled, pointerIsDown, let p = imagePoint(event) else { return }
        pointerIsDown = false
        handle(editor.pointerUp(p: p, m: Self.modifiers(event), zoom: zoomValue))
        updateCursor(event)
    }

    override func scrollWheel(with event: NSEvent) {
        guard isInteractionEnabled else { return }
        let factor: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 10
        followsFit = false
        viewport?.pan(byView: CGSize(width: event.scrollingDeltaX * factor, height: event.scrollingDeltaY * factor))
        viewportChanged()
    }

    override func magnify(with event: NSEvent) {
        guard isInteractionEnabled else { return }
        zoom(by: 1 + event.magnification, around: convert(event.locationInWindow, from: nil))
    }

    // MARK: Cursor

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .cursorUpdate, .activeInKeyWindow, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    override func mouseMoved(with event: NSEvent) { updateCursor(event) }
    override func cursorUpdate(with event: NSEvent) { updateCursor(event) }

    private func updateCursor(_ event: NSEvent) {
        guard isInteractionEnabled else { return NSCursor.arrow.set() }
        if spaceHeld {
            (panAnchor == nil ? NSCursor.openHand : NSCursor.closedHand).set()
            return
        }
        guard let p = imagePoint(event) else { return NSCursor.arrow.set() }
        Self.cursor(for: editor.cursorAt(p: p, zoom: zoomValue)).set()
    }

    static func cursor(for kind: CursorKind) -> NSCursor {
        switch kind {
        case .arrow: return .arrow
        case .crosshair: return .crosshair
        case .move: return .openHand
        case .text: return .iBeam
        case .resizeEw: return resize(.left, fallback: .resizeLeftRight)
        case .resizeNs: return resize(.top, fallback: .resizeUpDown)
        case .resizeNwse: return resize(.topLeft, fallback: .crosshair)
        case .resizeNesw: return resize(.topRight, fallback: .crosshair)
        }
    }

    private static func resize(_ position: FrameResizePosition, fallback: @autoclosure () -> NSCursor) -> NSCursor {
        if #available(macOS 15.0, *) {
            let p: NSCursor.FrameResizePosition
            switch position {
            case .left: p = .left
            case .top: p = .top
            case .topLeft: p = .topLeft
            case .topRight: p = .topRight
            }
            return NSCursor.frameResize(position: p, directions: .all)
        }
        return fallback()
    }

    private enum FrameResizePosition { case left, top, topLeft, topRight }

    // MARK: Keys

    override func keyDown(with event: NSEvent) {
        guard isInteractionEnabled else { return }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let shift = flags.contains(.shift)
        let step = Float(decoded.scale) * (shift ? 10 : 1)
        switch event.keyCode {
        case 49:   // Space: hold to pan
            if !event.isARepeat {
                spaceHeld = true
                NSCursor.openHand.set()
            }
            return
        case 51, 117:
            handle(editor.deleteSelection())
            return
        case 123: handle(editor.nudgeSelection(dx: -step, dy: 0)); return
        case 124: handle(editor.nudgeSelection(dx: step, dy: 0)); return
        case 125: handle(editor.nudgeSelection(dx: 0, dy: step)); return
        case 126: handle(editor.nudgeSelection(dx: 0, dy: -step)); return
        case 36, 76:
            if editor.tool() == .crop, !flags.contains(.command) {
                handle(editor.applyCrop())
                return
            }
        case 53:
            handle(editor.tool() == .crop ? editor.cancelCrop() : editor.clearSelection())
            return
        default:
            break
        }
        // Tool keys and the other editor shortcuts are the user's to choose.
        if delegate?.canvas(self, handleShortcut: event) == true { return }
        super.keyDown(with: event)
    }

    override func keyUp(with event: NSEvent) {
        if event.keyCode == 49 {
            spaceHeld = false
            panAnchor = nil
            NSCursor.arrow.set()
            return
        }
        super.keyUp(with: event)
    }

    // MARK: Menu actions (responder chain)

    @objc func zoomIn(_ sender: Any?) { zoom(by: 1.25) }
    @objc func zoomOut(_ sender: Any?) { zoom(by: 1 / 1.25) }
    @objc func zoomToFit(_ sender: Any?) { fitToWindow() }
    @objc func zoomToActualSize(_ sender: Any?) { zoomToActualSize() }
    @objc func delete(_ sender: Any?) { handle(editor.deleteSelection()) }
    @objc func duplicate(_ sender: Any?) { handle(editor.duplicateSelection()) }
}

extension CanvasView: NSMenuItemValidation {
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        guard isInteractionEnabled else { return false }
        switch menuItem.action {
        case #selector(delete(_:)), #selector(duplicate(_:)): return editor.selection() != nil
        default: return true
        }
    }
}
