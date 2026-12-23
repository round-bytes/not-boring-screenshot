import AppKit

/// All-In-One's left panel: one button per mode, a symbol above its name.
@MainActor
final class ModePanel: CapturePanel {
    /// A button was clicked, with the event's modifiers.
    var onPick: ((AllInOneMode, NSEvent.ModifierFlags?) -> Void)?
    let buttons: [ModeButton]
    let size: CGSize

    var highlighted: AllInOneMode = .area {
        didSet { buttons.forEach { $0.isLit = $0.mode == highlighted } }
    }

    init() {
        let inset = ChromeDrawing.capturePanelInset, side = ChromeDrawing.modeButtonSize
        let content = NSView()
        var x = inset
        var buttons: [ModeButton] = []
        for (index, group) in AllInOneMode.availableGroups.enumerated() {
            if index > 0 {
                let divider = BarDivider()
                divider.frame = CGRect(x: x, y: inset, width: BarDivider.width, height: side.height)
                content.addSubview(divider)
                x += BarDivider.width
            }
            for mode in group {
                let button = ModeButton(mode: mode)
                button.frame = CGRect(origin: CGPoint(x: x, y: inset), size: side)
                content.addSubview(button)
                buttons.append(button)
                x += side.width
            }
        }
        self.buttons = buttons
        size = CGSize(width: x + inset, height: ChromeDrawing.capturePanelHeight)
        content.frame = CGRect(origin: .zero, size: size)
        super.init(content: content)
        for button in buttons {
            button.onPress = { [weak self] in self?.onPick?($0, NSApp.currentEvent?.modifierFlags) }
            button.isLit = button.mode == highlighted
        }
    }

    func button(for mode: AllInOneMode) -> ModeButton? { buttons.first { $0.mode == mode } }
}

/// One mode: its symbol, its name under it, an accent fill when highlighted.
@MainActor
final class ModeButton: ChromeButton {
    let mode: AllInOneMode
    var onPress: ((AllInOneMode) -> Void)?
    var isLit = false {
        didSet {
            lookChanged(isLit != oldValue)
            setAccessibilityValue(isLit ? "selected" : "")
        }
    }

    init(mode: AllInOneMode) {
        self.mode = mode
        super.init(frame: .zero)
        worksWhileInactive = true
        title = mode.title
        isBordered = false
        setButtonType(.momentaryPushIn)
        target = self
        action = #selector(pressed)
        toolTip = "\(mode.title) (\(mode.key.uppercased()))"
        setAccessibilityLabel(mode.title)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    @objc private func pressed() { onPress?(mode) }

    override var isFlipped: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let radius = ChromeDrawing.modeButtonCornerRadius
        let shape = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 0), xRadius: radius, yRadius: radius)
        var ink = NSColor.labelColor
        if isLit {
            NSColor.controlAccentColor.setFill()
            shape.fill()
            ink = .white
        }
        drawPointerFill(shape)
        let text = NSAttributedString(string: mode.title, attributes: [.font: Typography.modeLabel, .foregroundColor: ink])
        let size = text.size()
        let font = Typography.modeLabel
        // The names share a line whatever the symbols' heights.
        let baseline: CGFloat = 10
        text.draw(at: CGPoint(x: ((bounds.width - size.width) / 2).rounded(), y: baseline + font.descender))
        guard let image = Icon.image(mode.role, mode.title, for: .mode) else { return }
        let top = baseline + font.capHeight, middle = top + (bounds.height - top) / 2
        ChromeDrawing.draw(image, in: CGRect(x: ((bounds.width - image.size.width) / 2).rounded(),
                                             y: (middle - image.size.height / 2).rounded(),
                                             width: image.size.width, height: image.size.height), tint: ink)
    }
}
