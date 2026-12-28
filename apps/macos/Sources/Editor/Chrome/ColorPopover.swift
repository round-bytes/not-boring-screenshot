import AppKit

/// The palette the colour pill opens: the preset colours as a strip of
/// dots, the current one ringed, names as tooltips or as labels beside the
/// dots, and a wheel that opens the full picker.
@MainActor
final class ColorPaletteView: NSView {
    static let columns = 1
    static let dotSide: CGFloat = 22

    let dots: [ColorDot]
    let otherButton: NSButton
    private var labels: [NSTextField] = []
    var onChoose: ((FfiColor) -> Void)?
    var onOther: (() -> Void)?
    private let showsNames: Bool

    init(current: FfiColor, showsNames: Bool) {
        self.showsNames = showsNames
        dots = EditorPalette.presets.map { ColorDot(preset: $0) }
        otherButton = NSButton(image: ColorWheel.image, target: nil, action: nil)
        super.init(frame: .zero)
        for dot in dots {
            dot.isCurrent = dot.preset.ffi == current
            dot.onPress = { [weak self] preset in self?.choose(preset) }
            addSubview(dot)
            if showsNames {
                let label = NSTextField(labelWithString: dot.preset.name)
                label.font = Typography.toolbarSecondary
                label.textColor = .secondaryLabelColor
                labels.append(label)
                addSubview(label)
            }
        }
        otherButton.isBordered = false
        otherButton.imagePosition = .imageOnly
        otherButton.setAccessibilityLabel(String(localized: .colorChooseAny))
        otherButton.target = self
        otherButton.action = #selector(other)
        otherButton.toolTip = String(localized: .colorChooseAny)
        addSubview(otherButton)
        frame.size = fittingSize
        layoutGrid()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private let padding: CGFloat = 10
    private var cell: NSSize { showsNames ? NSSize(width: 106, height: 30) : NSSize(width: 30, height: 30) }
    private var rows: Int { (dots.count + Self.columns - 1) / Self.columns }

    override var fittingSize: NSSize {
        NSSize(width: CGFloat(Self.columns) * cell.width + padding * 2,
               height: padding * 2 + CGFloat(rows) * cell.height + 6 + Self.wheelSide)
    }

    private static let wheelSide: CGFloat = 24

    override var isFlipped: Bool { true }

    private func layoutGrid() {
        for (i, dot) in dots.enumerated() {
            let y = padding + CGFloat(i) * cell.height
            dot.frame = NSRect(x: padding, y: y, width: 30, height: 30)
            if showsNames, labels.indices.contains(i) {
                labels[i].frame = NSRect(x: padding + 34, y: y + 7, width: cell.width - 34, height: 16)
            }
        }
        let side = Self.wheelSide
        otherButton.frame = NSRect(x: padding + 3, y: padding + CGFloat(rows) * cell.height + 6, width: side, height: side)
    }

    override func layout() {
        super.layout()
        layoutGrid()
    }

    /// Picks a preset, as a click on its dot does.
    func choose(_ preset: EditorPalette.Preset) {
        for dot in dots { dot.isCurrent = dot.preset == preset }
        onChoose?(preset.ffi)
    }

    @objc private func other() { onOther?() }
}

/// One dot of the palette: 22 points, ringed in the accent colour when
/// current.
@MainActor
final class ColorDot: NSButton {
    let preset: EditorPalette.Preset
    var onPress: ((EditorPalette.Preset) -> Void)?
    var isCurrent = false {
        didSet {
            needsDisplay = true
            setAccessibilityValue(isCurrent ? 1 : 0)
        }
    }

    init(preset: EditorPalette.Preset) {
        self.preset = preset
        super.init(frame: .zero)
        title = ""
        isBordered = false
        setButtonType(.momentaryPushIn)
        target = self
        action = #selector(pressed)
        toolTip = preset.name
        setAccessibilityLabel(preset.name)
        setAccessibilityRole(.radioButton)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    @objc private func pressed() { onPress?(preset) }

    override func draw(_ dirtyRect: NSRect) {
        let side = ColorPaletteView.dotSide
        let dot = NSRect(x: bounds.midX - side / 2, y: bounds.midY - side / 2, width: side, height: side)
        if isCurrent {
            let ring = NSBezierPath(ovalIn: dot.insetBy(dx: -3, dy: -3))
            ring.lineWidth = 2
            NSColor.controlAccentColor.setStroke()
            ring.stroke()
        }
        preset.color.setFill()
        NSBezierPath(ovalIn: dot).fill()
        let edge = NSBezierPath(ovalIn: dot.insetBy(dx: 0.25, dy: 0.25))
        edge.lineWidth = 0.5
        NSColor.tertiaryLabelColor.setStroke()
        edge.stroke()
        if isHighlighted {
            NSColor.black.withAlphaComponent(0.15).setFill()
            NSBezierPath(ovalIn: dot).fill()
        }
    }
}

/// The rainbow disc that opens the picker.
enum ColorWheel {
    static var image: NSImage {
        NSImage(size: NSSize(width: 22, height: 22), flipped: false) { rect in
            let centre = NSPoint(x: rect.midX, y: rect.midY)
            for step in 0..<36 {
                let wedge = NSBezierPath()
                wedge.move(to: centre)
                wedge.appendArc(withCenter: centre, radius: rect.width / 2, startAngle: CGFloat(step) * 10,
                                endAngle: CGFloat(step + 1) * 10 + 0.5)
                wedge.close()
                NSColor(colorSpace: .sRGB, hue: CGFloat(step) / 36, saturation: 0.85, brightness: 1, alpha: 1).setFill()
                wedge.fill()
            }
            return true
        }
    }
}

/// The popover around the palette, which grows into the picker and back.
@MainActor
final class ColorPopover: NSViewController {
    private let palette: ColorPaletteView
    private let makePicker: () -> ColorPickerView
    private weak var popover: NSPopover?

    private init(palette: ColorPaletteView, picker: @escaping () -> ColorPickerView) {
        self.palette = palette
        makePicker = picker
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func loadView() {
        view = palette
    }

    static func make(_ palette: ColorPaletteView, picker: @escaping () -> ColorPickerView) -> NSPopover {
        let controller = ColorPopover(palette: palette, picker: picker)
        let popover = NSPopover()
        // Stays up while the eyedropper is out on the screen.
        popover.behavior = .semitransient
        popover.contentViewController = controller
        popover.contentSize = palette.fittingSize
        controller.popover = popover
        palette.onOther = { [weak controller] in controller?.expand() }
        return popover
    }

    private func expand() {
        let picker = makePicker()
        picker.onCollapse = { [weak self] in
            guard let self else { return }
            self.swap(to: self.palette)
        }
        swap(to: picker)
    }

    private func swap(to content: NSView) {
        view = content
        popover?.contentSize = content.fittingSize
    }
}
