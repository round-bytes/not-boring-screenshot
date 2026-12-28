import AppKit

/// The full colour picker: the presets and the kept colours on the left; a
/// saturation square, hue and opacity bars, the hex code, the eyedropper and
/// the values on the right.
@MainActor
final class ColorPickerView: NSView, NSTextFieldDelegate {
    private(set) var value: ColorValue
    /// A colour was settled on: a click, the end of a drag, or a typed value.
    var onChoose: ((FfiColor) -> Void)?
    var onCollapse: (() -> Void)?
    /// Picks a colour from the screen; nil when the user cancels.
    var sample: (@escaping (NSColor?) -> Void) -> Void = { finish in
        guard ScreenPresence.isEnabled else { return finish(nil) }
        NSColorSampler().show { finish($0) }
    }

    let square = SaturationSquare(label: String(localized: .colorSaturationBrightness))
    let hueBar = ColorBar(label: String(localized: .colorHue))
    let opacityBar = ColorBar(label: String(localized: .colorAlpha))
    let hexField = NSTextField()
    /// Red, green, blue (0 to 255) and opacity (0 to 100).
    let channelFields = (0..<4).map { _ in NSTextField() }
    let eyedropper = NSButton()
    let addButton = NSButton()
    let collapseButton = NSButton()
    private(set) var presetDots: [ColorDot] = []
    private(set) var favoriteDots: [ColorDot] = []
    private var emptySlots: [EmptyColorSlot] = []
    private let preview = ColorPreview()
    private var channelLabels: [NSTextField] = []
    private let hexLabel = NSTextField(labelWithString: String(localized: .colorHex))
    private weak var store: FavoriteColorKeeping?

    private static let size = NSSize(width: 328, height: 344)
    private static let cell: CGFloat = 28
    private static let panelLeft: CGFloat = 84
    private static let panelWidth: CGFloat = 232

    init(current: FfiColor, store: FavoriteColorKeeping?) {
        value = ColorValue(current)
        self.store = store
        super.init(frame: NSRect(origin: .zero, size: Self.size))

        presetDots = EditorPalette.presets.map { dot($0) }
        for control in [square, hueBar, opacityBar, preview, hexField, hexLabel, eyedropper, addButton, collapseButton] as [NSView] {
            addSubview(control)
        }
        square.onDrag = { [weak self] point in
            guard let self else { return }
            self.value.saturation = point.x
            self.value.brightness = 1 - point.y
            self.show()
        }
        hueBar.onDrag = { [weak self] point in
            guard let self else { return }
            // The far end is the same red as the near one.
            self.value.hue = min(point.x, 0.999)
            self.show()
        }
        opacityBar.onDrag = { [weak self] point in
            self?.value.alpha = point.x
            self?.show()
        }
        for track in [square, hueBar, opacityBar] as [ColorTrack] {
            track.onRelease = { [weak self] in self?.settle() }
        }
        hueBar.content = .hues

        hexLabel.font = Typography.toolbarSecondary
        hexLabel.textColor = .secondaryLabelColor
        hexField.setAccessibilityLabel(String(localized: .colorHex))
        for (field, name) in zip(channelFields, ["R", "G", "B", String(localized: .colorAlpha)]) {
            field.setAccessibilityLabel(name)
            let label = NSTextField(labelWithString: name)
            label.font = Typography.toolbarSecondary
            label.textColor = .secondaryLabelColor
            label.alignment = .center
            channelLabels.append(label)
            addSubview(label)
            addSubview(field)
        }
        for field in channelFields + [hexField] {
            field.font = Typography.toolbarSecondary
            field.alignment = .center
            field.delegate = self
        }

        configure(eyedropper, symbol: "eyedropper", label: String(localized: .colorPickFromScreen), action: #selector(pickFromScreen))
        configure(collapseButton, symbol: "chevron.left", label: String(localized: .colorShowFewer), action: #selector(collapse))
        addButton.title = String(localized: .colorAddToMyColors)
        addButton.font = Typography.toolbar
        addButton.bezelStyle = .push
        addButton.bezelColor = .controlAccentColor
        addButton.target = self
        addButton.action = #selector(keep)
        addButton.isHidden = store == nil

        rebuildFavorites()
        layoutControls()
        show()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isFlipped: Bool { true }
    override var fittingSize: NSSize { Self.size }

    private func configure(_ button: NSButton, symbol: String, label: String, action: Selector) {
        button.image = Icon.image(symbol, label, for: .toolbar)
        button.title = ""
        button.imagePosition = .imageOnly
        button.isBordered = false
        button.toolTip = label
        button.setAccessibilityLabel(label)
        button.target = self
        button.action = action
    }

    private func dot(_ preset: EditorPalette.Preset) -> ColorDot {
        let dot = ColorDot(preset: preset)
        dot.onPress = { [weak self] preset in self?.choose(preset.ffi) }
        addSubview(dot)
        return dot
    }

    private func rebuildFavorites() {
        (favoriteDots as [NSView] + emptySlots).forEach { $0.removeFromSuperview() }
        let kept = store?.favorites ?? []
        favoriteDots = kept.map { color in
            let dot = dot(EditorPalette.Preset(color))
            let menu = NSMenu()
            let remove = NSMenuItem(title: String(localized: .colorRemoveFromMyColors), action: #selector(forget(_:)), keyEquivalent: "")
            remove.target = self
            remove.representedObject = ColorValue.hex(color)
            menu.addItem(remove)
            dot.menu = menu
            return dot
        }
        let slots = store == nil ? 0 : EditorPalette.presets.count - kept.count
        emptySlots = (0..<max(slots, 0)).map { _ in EmptyColorSlot() }
        emptySlots.forEach(addSubview)
        layoutColumns()
        markCurrent()
    }

    private func layoutColumns() {
        for (column, views) in [presetDots as [NSView], favoriteDots as [NSView] + emptySlots].enumerated() {
            for (row, view) in views.enumerated() {
                view.frame = NSRect(x: 10 + CGFloat(column) * (Self.cell + 4), y: 10 + CGFloat(row) * Self.cell,
                                    width: Self.cell, height: Self.cell)
            }
        }
    }

    private func layoutControls() {
        let x = Self.panelLeft, width = Self.panelWidth
        square.frame = NSRect(x: x, y: 12, width: width, height: 150)
        hueBar.frame = NSRect(x: x, y: 172, width: width, height: 16)
        opacityBar.frame = NSRect(x: x, y: 194, width: width, height: 16)
        preview.frame = NSRect(x: x, y: 220, width: 26, height: 26)
        hexLabel.frame = NSRect(x: x + 34, y: 225, width: 30, height: 16)
        hexField.frame = NSRect(x: x + 66, y: 221, width: width - 100, height: 24)
        eyedropper.frame = NSRect(x: x + width - 26, y: 220, width: 26, height: 26)
        let channel = (width - 18) / 4
        for (i, (field, label)) in zip(channelFields, channelLabels).enumerated() {
            let left = x + CGFloat(i) * (channel + 6)
            field.frame = NSRect(x: left, y: 256, width: channel, height: 24)
            label.frame = NSRect(x: left, y: 281, width: channel, height: 16)
        }
        addButton.frame = NSRect(x: x, y: 305, width: width, height: 28)
        collapseButton.frame = NSRect(x: 24, y: Self.size.height - 36, width: 30, height: 26)
    }

    /// Makes every control show the value.
    private func show() {
        let colour = value.ffi
        square.hue = value.hue
        square.position = CGPoint(x: value.saturation, y: 1 - value.brightness)
        hueBar.position = CGPoint(x: value.hue, y: 0.5)
        opacityBar.content = .opacity(EditorPalette.color(colour))
        opacityBar.position = CGPoint(x: value.alpha, y: 0.5)
        preview.color = EditorPalette.color(colour)
        hexField.stringValue = ColorValue.hex(colour)
        let channels = [Int(colour.r), Int(colour.g), Int(colour.b), Int((value.alpha * 100).rounded())]
        for (field, number) in zip(channelFields, channels) { field.stringValue = "\(number)" }
    }

    private func markCurrent() {
        for dot in presetDots + favoriteDots { dot.isCurrent = dot.preset.ffi == value.ffi }
    }

    private func settle() {
        markCurrent()
        onChoose?(value.ffi)
    }

    /// Picks a colour outright, as a click on a dot does.
    func choose(_ color: FfiColor) {
        value = ColorValue(color)
        show()
        settle()
    }

    /// A typed value. Anything that is not one leaves the colour as it was.
    func controlTextDidEndEditing(_ notification: Notification) {
        guard let field = notification.object as? NSTextField else { return }
        commit(field)
    }

    func commit(_ field: NSTextField) {
        var colour = value.ffi
        if field === hexField {
            guard let typed = ColorValue.color(hex: field.stringValue) else { return show() }
            colour = typed
        } else {
            guard let channel = channelFields.firstIndex(of: field), let number = Int(field.stringValue) else { return show() }
            let byte = UInt8(min(max(number, 0), 255))
            switch channel {
            case 0: colour.r = byte
            case 1: colour.g = byte
            case 2: colour.b = byte
            default: colour.a = UInt8((CGFloat(min(max(number, 0), 100)) * 255 / 100).rounded())
            }
        }
        // Leaving a field unchanged is not a choice.
        guard colour != value.ffi else { return show() }
        choose(colour)
    }

    @objc private func pickFromScreen() {
        sample { [self] picked in
            guard let picked else { return }
            var colour = EditorPalette.ffi(picked)
            colour.a = value.ffi.a
            choose(colour)
        }
    }

    @objc private func keep() {
        store?.addFavorite(value.ffi)
        rebuildFavorites()
    }

    @objc private func forget(_ item: NSMenuItem) {
        guard let hex = item.representedObject as? String, let color = ColorValue.color(hex: hex) else { return }
        store?.removeFavorite(color)
        rebuildFavorites()
    }

    @objc private func collapse() { onCollapse?() }
}

/// A dashed circle where a kept colour will go.
final class EmptyColorSlot: NSView {
    override func draw(_ dirtyRect: NSRect) {
        let side = ColorPaletteView.dotSide
        let ring = NSBezierPath(ovalIn: NSRect(x: bounds.midX - side / 2, y: bounds.midY - side / 2, width: side, height: side)
            .insetBy(dx: 0.5, dy: 0.5))
        ring.lineWidth = 1
        ring.setLineDash([3, 3], count: 2, phase: 0)
        NSColor.tertiaryLabelColor.setStroke()
        ring.stroke()
    }
}

/// The colour now, as a disc.
final class ColorPreview: NSView {
    var color = NSColor.clear {
        didSet { needsDisplay = true }
    }

    override func draw(_ dirtyRect: NSRect) {
        let disc = NSBezierPath(ovalIn: bounds.insetBy(dx: 0.5, dy: 0.5))
        color.setFill()
        disc.fill()
        disc.lineWidth = 0.5
        NSColor.tertiaryLabelColor.setStroke()
        disc.stroke()
    }
}
