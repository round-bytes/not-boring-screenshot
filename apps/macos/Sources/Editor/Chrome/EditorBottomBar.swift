import AppKit

/// A choice from the zoom pill's menu.
enum ZoomChoice: Equatable {
    case fit, percent(Int), zoomIn, zoomOut
}

@MainActor
protocol EditorBottomBarDelegate: AnyObject {
    func bottomBarZoom(_ choice: ZoomChoice)
    func bottomBarShare(from view: NSView)
    func bottomBarPin()
    func bottomBarCopy()
    func bottomBarUpload()
}

/// The editor's bottom bar: the zoom pill at the left, the Drag Me pill in
/// the middle, and Share, Pin, Copy (and Upload with cloud) at the right.
/// In crop mode: the zoom pill, "Snap to edges" with its hint, and "Revert
/// to Original" at the right.
@MainActor
final class EditorBottomBar: NSView {
    weak var delegate: EditorBottomBarDelegate?
    weak var cropDelegate: CropControlsDelegate?
    static let height: CGFloat = 52
    static let zoomPercents = [50, 100, 200, 400]

    let zoomPill = MenuPill(name: String(localized: .editorZoom))
    let dragPill = DragMePill()
    let shareButton = EditorBottomBar.action(String(localized: .editorShare), .share)
    let pinButton = EditorBottomBar.action(String(localized: .commonPin), .barPin)
    let copyButton = EditorBottomBar.action(String(localized: .commonCopy), .barCopy)
    let uploadButton = EditorBottomBar.action(String(localized: .commonUpload), .barUpload)
    let snapCheckbox = NSButton(checkboxWithTitle: String(localized: .editorSnapToEdges), target: nil, action: nil)
    let snapHint = PassThroughLabel(labelWithString: String(localized: .editorSnapHint))
    let revertButton = PillButton(name: String(localized: .editorRevert), parts: [.text(String(localized: .editorRevert))])
    private let background = Glass.barBackground()
    private let separator = BarSeparator()
    private(set) var zoomPercent = 100
    private(set) var showsUpload = false
    /// Crop mode's state; nil outside it.
    private(set) var crop: CropChromeState?

    private static func action(_ name: String, _ role: Icon.Role) -> PillButton {
        PillButton(name: name, parts: Icon.image(role, name).map { [.image($0)] } ?? [.text(name)], square: true)
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        addSubview(background)
        addSubview(separator)
        for view in [zoomPill, dragPill, shareButton, pinButton, copyButton, uploadButton] as [NSView] { addSubview(view) }
        uploadButton.isHidden = true
        zoomPill.body.minimumWidth = 70
        zoomPill.body.padding = 7.5
        zoomPill.body.chevronInset = 9
        zoomPill.makeMenu = { [weak self] in self?.zoomMenu() ?? NSMenu() }
        shareButton.onPress = { [weak self] in
            guard let self else { return }
            self.delegate?.bottomBarShare(from: self.shareButton)
        }
        pinButton.onPress = { [weak self] in self?.delegate?.bottomBarPin() }
        copyButton.onPress = { [weak self] in self?.delegate?.bottomBarCopy() }
        uploadButton.onPress = { [weak self] in self?.delegate?.bottomBarUpload() }
        snapCheckbox.font = Typography.barCheckbox
        snapCheckbox.target = self
        snapCheckbox.action = #selector(snapChanged)
        snapHint.font = Typography.barHint
        snapHint.textColor = .secondaryLabelColor
        revertButton.onPress = { [weak self] in self?.cropDelegate?.cropRevert() }
        for view in [snapCheckbox, snapHint, revertButton] as [NSView] {
            view.isHidden = true
            addSubview(view)
        }
        update(zoomPercent: 100, showsUpload: false)
        setAccessibilityElement(true)
        setAccessibilityRole(.toolbar)
        setAccessibilityLabel(String(localized: .editorExport))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func update(zoomPercent: Int, showsUpload: Bool) {
        self.zoomPercent = zoomPercent
        self.showsUpload = showsUpload
        zoomPill.shown = [.text("\(zoomPercent)%")]
        uploadButton.isHidden = !showsUpload || crop != nil
        needsLayout = true
    }

    /// Shows crop mode's controls for `crop`, or the export controls for nil.
    func update(crop: CropChromeState?) {
        self.crop = crop
        if let crop {
            snapCheckbox.state = crop.snapping ? .on : .off
            revertButton.isEnabled = crop.canRevert
        }
        needsLayout = true
    }

    @objc private func snapChanged() {
        cropDelegate?.cropSetSnapping(snapCheckbox.state == .on)
    }

    /// The action buttons on show, left to right.
    var actionButtons: [PillButton] {
        [shareButton, pinButton, copyButton] + (showsUpload ? [uploadButton] : [])
    }

    /// False while the image is being written: the actions wait.
    var isEnabled = true {
        didSet {
            for button in [shareButton, pinButton, copyButton, uploadButton] { button.isEnabled = isEnabled }
            dragPill.alphaValue = isEnabled ? 1 : 0.5
        }
    }

    private func zoomMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.addItem(ActionMenuItem(title: String(localized: .mainMenuZoomToFit)) { [weak self] in self?.delegate?.bottomBarZoom(.fit) })
        for percent in Self.zoomPercents {
            menu.addItem(ActionMenuItem(title: "\(percent)%", checked: percent == zoomPercent) { [weak self] in
                self?.delegate?.bottomBarZoom(.percent(percent))
            })
        }
        menu.addItem(.separator())
        menu.addItem(ActionMenuItem(title: String(localized: .mainMenuZoomIn)) { [weak self] in self?.delegate?.bottomBarZoom(.zoomIn) })
        menu.addItem(ActionMenuItem(title: String(localized: .mainMenuZoomOut)) { [weak self] in self?.delegate?.bottomBarZoom(.zoomOut) })
        return menu
    }

    override func layout() {
        super.layout()
        background.frame = bounds
        let scale = window?.backingScaleFactor ?? 2
        separator.frame = NSRect(x: 0, y: bounds.height - 1 / scale, width: bounds.width, height: 1 / scale)
        let side = ChromeDrawing.barPillHeight
        let y = ((bounds.height - side) / 2).rounded()
        let inset = EditorTopBar.edgeInset
        zoomPill.frame = NSRect(x: inset, y: y, width: zoomPill.naturalWidth, height: side)
        let cropping = crop != nil
        for view in [dragPill, shareButton, pinButton, copyButton] as [NSView] { view.isHidden = cropping }
        uploadButton.isHidden = cropping || !showsUpload
        for view in [snapCheckbox, snapHint, revertButton] as [NSView] { view.isHidden = !cropping }
        if cropping {
            layoutCrop(y: y)
            return
        }
        var x = bounds.width - inset
        for button in actionButtons.reversed() {
            x -= ChromeDrawing.glyphButtonWidth
            button.frame = NSRect(x: x, y: y, width: ChromeDrawing.glyphButtonWidth, height: side)
            x -= ChromeDrawing.barPillGap
        }
        // Centred in the bar, kept clear of both sides.
        let width = dragPill.naturalWidth
        let left = zoomPill.frame.maxX + 12, right = x + ChromeDrawing.barPillGap - 12
        let centred = ((bounds.width - width) / 2).rounded()
        let height = ChromeDrawing.dragPillHeight
        dragPill.frame = NSRect(x: min(max(centred, left), right - width), y: ((bounds.height - height) / 2).rounded(), width: width, height: height)
        dragPill.isHidden = right - left < width
    }

    /// Crop mode: "Snap to edges" and its hint after the zoom pill, while
    /// they fit before "Revert to Original" at the right (the hint goes
    /// first).
    private func layoutCrop(y: CGFloat) {
        let side = ChromeDrawing.barPillHeight
        let inset = EditorTopBar.edgeInset
        let revertWidth = revertButton.naturalWidth
        revertButton.frame = NSRect(x: bounds.width - inset - revertWidth, y: y, width: revertWidth, height: side)
        let limit = revertButton.frame.minX - 12
        var x = zoomPill.frame.maxX + 20
        let midY = y + side / 2
        let check = snapCheckbox.fittingSize
        snapCheckbox.isHidden = x + check.width > limit
        snapCheckbox.frame = NSRect(x: x, y: (midY - check.height / 2).rounded(), width: check.width, height: check.height)
        x += check.width + 8
        let hint = snapHint.fittingSize
        snapHint.isHidden = snapCheckbox.isHidden || x + hint.width > limit
        snapHint.frame = NSRect(x: x, y: (midY - hint.height / 2).rounded(), width: hint.width, height: hint.height)
    }

    // Empty parts drag the window, as the title bar does.
    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        if event.clickCount == 2 {
            EditorTopBar.titleBarDoubleClick(window)
        } else {
            window.performDrag(with: event)
        }
    }
}

/// A hairline along the bar's top edge.
private final class BarSeparator: NSView {
    override func draw(_ dirtyRect: NSRect) {
        NSColor.separatorColor.setFill()
        bounds.fill()
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// The Drag Me pill: grip, "Drag Me", grip; dragging it drags the finished
/// image out.
@MainActor
final class DragMePill: Pill {
    let body: DragHandleView

    init() {
        body = DragHandleView()
        super.init(content: body, cornerRadius: ChromeDrawing.dragPillHeight / 2, fill: Glass.groupFill, edge: Glass.outlinedEdge)
    }

    override var naturalWidth: CGFloat { body.naturalWidth }
}
