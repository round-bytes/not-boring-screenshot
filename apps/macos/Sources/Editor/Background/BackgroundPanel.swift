import AppKit

@MainActor
protocol BackgroundPanelDelegate: AnyObject {
    /// A click: one undo step. Nil removes the background.
    func backgroundPanelSet(_ b: FfiBackground?)
    /// A slider drag: began, each value, ended; one undo step.
    func backgroundPanelBeganAdjusting()
    func backgroundPanelAdjusted(_ b: FfiBackground)
    func backgroundPanelEndedAdjusting()
    /// The dashed tile: choose an image file to add.
    func backgroundPanelAddImage()
    func backgroundPanelRemoveImage(id: String)
    /// The plus beside the presets: save the background under a name.
    func backgroundPanelSavePreset()
    func backgroundPanelApplyPreset(_ preset: BackgroundPreset)
    func backgroundPanelDeletePreset(_ preset: BackgroundPreset)
    /// The rainbow dot: the system colour panel.
    func backgroundPanelPickColor()
}

/// The Background panel: on the left of the canvas, scrolling, on the bars'
/// material with a hairline at its right edge. Top to bottom: presets,
/// None, gradients, wallpapers, blurred, plain colours, padding, inset with
/// auto-balance, shadow and corners, alignment and ratio.
@MainActor
final class BackgroundPanel: NSView {
    weak var delegate: BackgroundPanelDelegate?

    let presetsPill = MenuPill(name: String(localized: .backgroundPresets))
    let addPresetButton = PillButton(name: String(localized: .backgroundSavePreset), parts: Icon.image(.plus, String(localized: .backgroundSavePreset)).map { [.image($0)] } ?? [.text("+")],
                                     square: true)
    let noneButton = PillButton(name: String(localized: .backgroundNone), parts: [.text(String(localized: .commonNone))])
    let showLessButton = NSButton(title: String(localized: .backgroundShowLess), target: nil, action: nil)
    let gradientGrid = SwatchGrid(name: String(localized: .backgroundGradients))
    let wallpaperGrid = SwatchGrid(name: String(localized: .backgroundWallpapers))
    let blurredGrid = SwatchGrid(name: String(localized: .backgroundBlurred))
    let colorDots = ColorDots(dots: BackgroundPanel.plainColors)
    let paddingSlider = BackgroundSlider(name: String(localized: .backgroundPadding), range: 0...240)
    let insetSlider = BackgroundSlider(name: String(localized: .backgroundInset), range: 0...96)
    let autoBalanceBox = NSButton(checkboxWithTitle: String(localized: .backgroundAutoBalance), target: nil, action: nil)
    let shadowSlider = BackgroundSlider(name: String(localized: .commonShadow), range: 0...1)
    let cornersSlider = BackgroundSlider(name: String(localized: .backgroundCorners), range: 0...48)
    let alignmentGrid = AlignmentGrid()
    let ratioPill = MenuPill(name: String(localized: .backgroundRatio))

    /// The background shown; nil while there is none.
    private(set) var background: FfiBackground?
    /// The last background shown, which a click builds on while there is none.
    private var lastBackground = defaultBackground()
    private(set) var wallpapers: [BackgroundWallpaper] = []
    private(set) var presets: [BackgroundPreset] = []
    /// False after "Show less": one row of gradients.
    private(set) var showsAllGradients = true

    private let backdrop = Glass.barBackground()
    private let edge = PanelEdge()
    let scrollView = NSScrollView()
    private let content = PanelContent()
    private var titles: [Section: NSTextField] = [:]

    /// The sections that have a title over them.
    enum Section: CaseIterable {
        case gradients, wallpapers, blurred, plainColor, padding, inset, shadow, corners, alignment, ratio

        var title: String {
            switch self {
            case .gradients: String(localized: .backgroundGradients)
            case .wallpapers: String(localized: .backgroundWallpapers)
            case .blurred: String(localized: .backgroundBlurred)
            case .plainColor: String(localized: .backgroundPlainColor)
            case .padding: String(localized: .backgroundPadding)
            case .inset: String(localized: .backgroundInset)
            case .shadow: String(localized: .commonShadow)
            case .corners: String(localized: .backgroundCorners)
            case .alignment: String(localized: .backgroundAlignment)
            case .ratio: String(localized: .backgroundRatio)
            }
        }
    }
    static let ratios: [(title: String, ratio: FrameRatio)] = [
        (String(localized: .commonAuto), .auto), ("1:1", .ratio(w: 1, h: 1)), ("4:3", .ratio(w: 4, h: 3)), ("3:2", .ratio(w: 3, h: 2)),
        ("16:9", .ratio(w: 16, h: 9)), ("9:16", .ratio(w: 9, h: 16)),
    ]
    static let tones: [(name: String, tone: BackgroundTone)] = [(String(localized: .backgroundToneLight), .light), (String(localized: .backgroundToneMid), .mid), (String(localized: .backgroundToneDark), .dark)]

    /// Row one: black, white, six hues, transparent. Row two: dark and light
    /// grey, lighter tints of the six hues, the colour panel.
    static let plainColors: [ColorDots.Dot] = {
        func dot(_ name: String, _ hex: UInt32) -> ColorDots.Dot {
            .color(FfiColor(r: UInt8((hex >> 16) & 0xFF), g: UInt8((hex >> 8) & 0xFF), b: UInt8(hex & 0xFF), a: 255), name: name)
        }
        return [
            dot(String(localized: .colorBlack), 0x000000), dot(String(localized: .colorWhite), 0xFFFFFF), dot(String(localized: .colorRed), 0xF23D3D), dot(String(localized: .colorOrange), 0xFF8A1F),
            dot(String(localized: .colorYellow), 0xFFD21F), dot(String(localized: .colorGreen), 0x2FBF71), dot(String(localized: .colorBlue), 0x1E88FF), dot(String(localized: .colorPurple), 0x8E5CF7), .transparent,
            dot(String(localized: .colorDarkGrey), 0x4D4D4D), dot(String(localized: .colorLightGrey), 0xD1D1D1), dot(String(localized: .colorLightRed), 0xF9A8A8), dot(String(localized: .colorLightOrange), 0xFFCB96),
            dot(String(localized: .colorLightYellow), 0xFFEA99), dot(String(localized: .colorLightGreen), 0xA6E4C2), dot(String(localized: .colorLightBlue), 0xA5CDFF),
            dot(String(localized: .colorLightPurple), 0xCDB7FB), .picker,
        ]
    }()

    /// The built-in gradients as swatches, drawn by the core once.
    static let gradientSwatches: [NSImage] = {
        let side = Int(ChromeDrawing.swatchSide * 2)
        return (0..<gradientCount()).map { id in
            var data = Data(count: side * side * 4)
            gradientSwatch(id: id, size: UInt32(side), out: &data)
            let image = ImageCodec.makeImage(rgba: data, width: side, height: side, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
            return image.map { NSImage(cgImage: $0, size: NSSize(width: side, height: side)) } ?? NSImage()
        }
    }()

    override init(frame: NSRect) {
        super.init(frame: frame)
        addSubview(backdrop)
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.borderType = .noBorder
        scrollView.documentView = content
        addSubview(scrollView)
        addSubview(edge)
        for section in Section.allCases {
            let label = NSTextField(labelWithString: section.title)
            label.font = Typography.toolbarSecondary
            label.textColor = .secondaryLabelColor
            titles[section] = label
            content.addSubview(label)
        }
        let views: [NSView] = [presetsPill, addPresetButton, noneButton, showLessButton, gradientGrid, wallpaperGrid, blurredGrid,
                               colorDots, paddingSlider, insetSlider, autoBalanceBox, shadowSlider, cornersSlider,
                               alignmentGrid, ratioPill]
        for view in views { content.addSubview(view) }
        wire()
        update(nil, blurredSwatches: [], wallpapers: [], presets: [])
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(String(localized: .backgroundTitle))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    // MARK: State

    /// Shows `background` (nil: none) and the lists the sections offer.
    func update(_ background: FfiBackground?, blurredSwatches: [NSImage], wallpapers: [BackgroundWallpaper],
                presets: [BackgroundPreset]) {
        self.background = background
        if let background { lastBackground = background }
        self.wallpapers = wallpapers
        self.presets = presets
        if gradientGrid.items.isEmpty {
            gradientGrid.items = Self.gradientSwatches.enumerated().map { .image($1, name: String(localized: .backgroundGradientName(number: String($0 + 1))), removable: false) }
        }
        blurredGrid.items = zip(blurredSwatches, Self.tones).map { .image($0, name: String(localized: .backgroundBlurredName(tone: $1.name)), removable: false) }
        wallpaperGrid.items = wallpapers.map { .image($0.thumbnail, name: $0.name, removable: $0.removable) } + [.add(name: String(localized: .backgroundAddImage))]

        let fill = background?.fill
        gradientGrid.chosen = nil
        wallpaperGrid.chosen = nil
        blurredGrid.chosen = nil
        colorDots.chosen = nil
        switch fill {
        case .gradient(let id): gradientGrid.chosen = Int(id)
        case .image(let id): wallpaperGrid.chosen = wallpapers.firstIndex { $0.id == id }
        case .blurred(let tone): blurredGrid.chosen = Self.tones.firstIndex { $0.tone == tone }
        case .color(let color):
            colorDots.chosen = colorDots.dots.firstIndex { if case .color(let c, _) = $0 { c == color } else { false } }
        case .transparent: colorDots.chosen = colorDots.dots.firstIndex(of: .transparent)
        case nil: break
        }
        let shown = background ?? lastBackground
        paddingSlider.doubleValue = Double(shown.padding)
        insetSlider.doubleValue = Double(shown.inset)
        shadowSlider.doubleValue = Double(shown.shadow)
        cornersSlider.doubleValue = Double(shown.corners)
        autoBalanceBox.state = shown.autoBalance ? .on : .off
        alignmentGrid.chosen = background == nil ? nil : shown.alignment
        ratioPill.shown = [.text(Self.ratios.first { $0.ratio == shown.ratio }?.title ?? String(localized: .commonAuto))]
        presetsPill.shown = [.text(String(localized: .backgroundPresetsEllipsis))]
        let on = background != nil
        for slider in [paddingSlider, insetSlider, shadowSlider, cornersSlider] { slider.isEnabled = on }
        autoBalanceBox.isEnabled = on
        alignmentGrid.isEnabled = on
        ratioPill.body.isEnabled = on
        addPresetButton.isEnabled = on
        noneButton.isLit = !on
        needsLayout = true
    }

    // MARK: Actions

    private func wire() {
        presetsPill.makeMenu = { [weak self] in self?.presetsMenu() ?? NSMenu() }
        ratioPill.makeMenu = { [weak self] in self?.ratioMenu() ?? NSMenu() }
        addPresetButton.onPress = { [weak self] in self?.delegate?.backgroundPanelSavePreset() }
        noneButton.onPress = { [weak self] in self?.delegate?.backgroundPanelSet(nil) }
        showLessButton.isBordered = false
        showLessButton.target = self
        showLessButton.action = #selector(toggleGradients)
        styleShowLess()
        gradientGrid.onChoose = { [weak self] index in self?.setFill(.gradient(id: UInt8(index))) }
        wallpaperGrid.onChoose = { [weak self] index in
            guard let self else { return }
            if index < self.wallpapers.count {
                self.setFill(.image(id: self.wallpapers[index].id))
            } else {
                self.delegate?.backgroundPanelAddImage()
            }
        }
        wallpaperGrid.onRemove = { [weak self] index in
            guard let self, index < self.wallpapers.count else { return }
            self.delegate?.backgroundPanelRemoveImage(id: self.wallpapers[index].id)
        }
        blurredGrid.onChoose = { [weak self] index in
            guard index < Self.tones.count else { return }
            self?.setFill(.blurred(tone: Self.tones[index].tone))
        }
        colorDots.onChoose = { [weak self] index in
            guard let self else { return }
            switch self.colorDots.dots[index] {
            case .color(let color, _): self.setFill(.color(color: color))
            case .transparent: self.setFill(.transparent)
            case .picker: self.delegate?.backgroundPanelPickColor()
            }
        }
        wireSlider(paddingSlider) { $0.padding = $1 }
        wireSlider(insetSlider) { $0.inset = $1 }
        wireSlider(shadowSlider) { $0.shadow = $1 }
        wireSlider(cornersSlider) { $0.corners = $1 }
        autoBalanceBox.font = Typography.toolbarSecondary
        autoBalanceBox.target = self
        autoBalanceBox.action = #selector(autoBalanceChanged)
        alignmentGrid.onChoose = { [weak self] alignment in self?.change { $0.alignment = alignment } }
    }

    private func wireSlider(_ slider: BackgroundSlider, _ set: @escaping (inout FfiBackground, Float) -> Void) {
        slider.onBegin = { [weak self] in self?.delegate?.backgroundPanelBeganAdjusting() }
        slider.onChange = { [weak self] value in
            guard let self, var b = self.background else { return }
            set(&b, value)
            self.background = b
            self.lastBackground = b
            self.delegate?.backgroundPanelAdjusted(b)
        }
        slider.onEnd = { [weak self] in self?.delegate?.backgroundPanelEndedAdjusting() }
    }

    /// A new fill on the background shown, or on the last one while there
    /// is none.
    private func setFill(_ fill: FfiFill) {
        var b = background ?? lastBackground
        b.fill = fill
        delegate?.backgroundPanelSet(b)
    }

    private func change(_ edit: (inout FfiBackground) -> Void) {
        guard var b = background else { return }
        edit(&b)
        delegate?.backgroundPanelSet(b)
    }

    @objc private func autoBalanceChanged() {
        let on = autoBalanceBox.state == .on
        change { $0.autoBalance = on }
    }

    @objc private func toggleGradients() {
        showsAllGradients.toggle()
        gradientGrid.visibleRows = showsAllGradients ? nil : 1
        styleShowLess()
        needsLayout = true
    }

    private func styleShowLess() {
        let title = showsAllGradients ? String(localized: .backgroundShowLess) : String(localized: .backgroundShowMore)
        showLessButton.attributedTitle = NSAttributedString(string: title, attributes: [
            .font: Typography.toolbarSecondary, .foregroundColor: NSColor.controlAccentColor,
        ])
        showLessButton.setAccessibilityLabel(showsAllGradients ? String(localized: .backgroundShowFewerGradients) : String(localized: .backgroundShowAllGradients))
    }

    func presetsMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        if presets.isEmpty {
            let empty = NSMenuItem(title: String(localized: .backgroundNoSavedPresets), action: nil, keyEquivalent: "")
            empty.isEnabled = false
            menu.addItem(empty)
        }
        for preset in presets {
            menu.addItem(ActionMenuItem(title: preset.name) { [weak self] in self?.delegate?.backgroundPanelApplyPreset(preset) })
        }
        menu.addItem(.separator())
        let delete = NSMenuItem(title: String(localized: .backgroundDeletePreset), action: nil, keyEquivalent: "")
        let submenu = NSMenu()
        for preset in presets {
            submenu.addItem(ActionMenuItem(title: preset.name) { [weak self] in self?.delegate?.backgroundPanelDeletePreset(preset) })
        }
        delete.submenu = submenu
        delete.isEnabled = !presets.isEmpty
        menu.addItem(delete)
        return menu
    }

    func ratioMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let current = background?.ratio
        for (title, ratio) in Self.ratios {
            menu.addItem(ActionMenuItem(title: title, checked: ratio == current) { [weak self] in
                self?.change { $0.ratio = ratio }
            })
        }
        return menu
    }

    // MARK: Layout

    /// The sections' names in the order they stand, top to bottom (tests).
    var sectionOrder: [String] {
        var places: [(String, NSPoint)] = [(String(localized: .backgroundPresets), presetsPill.frame.origin), (String(localized: .commonNone), noneButton.frame.origin)]
        for (section, label) in titles { places.append((section.title, label.frame.origin)) }
        return places.sorted { $0.1.y == $1.1.y ? $0.1.x < $1.1.x : $0.1.y < $1.1.y }.map(\.0)
    }

    /// The title label of a section (tests and renders).
    func titleLabel(_ title: String) -> NSTextField? { titles.values.first { $0.stringValue == title } }

    override func layout() {
        super.layout()
        backdrop.frame = bounds
        let scale = window?.backingScaleFactor ?? 2
        edge.frame = NSRect(x: bounds.width - 1 / scale, y: 0, width: 1 / scale, height: bounds.height)
        scrollView.frame = NSRect(x: 0, y: 0, width: bounds.width - 1 / scale, height: bounds.height)
        let height = layoutContent(width: ChromeDrawing.backgroundPanelWidth)
        content.frame = NSRect(x: 0, y: 0, width: scrollView.contentSize.width, height: max(height, scrollView.contentSize.height))
    }

    /// Places the sections down the content; returns the height used.
    private func layoutContent(width: CGFloat) -> CGFloat {
        let m = ChromeDrawing.panelInset
        let full = width - 2 * m
        let columnGap: CGFloat = 12
        let column = ((full - columnGap) / 2).rounded(.down)
        let pill = ChromeDrawing.pillHeight
        let sliderHeight = paddingSlider.fittingSize.height
        var y: CGFloat = 12

        func title(_ section: Section, x: CGFloat = m, at top: CGFloat) -> CGFloat {
            guard let label = titles[section] else { return 0 }
            let size = label.fittingSize
            label.frame = NSRect(x: x, y: top, width: min(size.width, full), height: size.height)
            return size.height
        }

        let plusWidth = ChromeDrawing.glyphButtonWidth
        presetsPill.frame = NSRect(x: m, y: y, width: full - plusWidth - 6, height: pill)
        addPresetButton.frame = NSRect(x: m + full - plusWidth, y: y, width: plusWidth, height: pill)
        y += pill + 10
        noneButton.frame = NSRect(x: m, y: y, width: full, height: pill)
        y += pill + 16

        let titleHeight = title(.gradients, at: y)
        let less = showLessButton.fittingSize
        showLessButton.frame = NSRect(x: m + full - less.width, y: y + (titleHeight - less.height) / 2, width: less.width,
                                      height: less.height)
        y += titleHeight + 2
        for (section, grid) in [(Section.gradients, gradientGrid), (.wallpapers, wallpaperGrid), (.blurred, blurredGrid)] {
            if section != .gradients { y += title(section, at: y) + 2 }
            grid.frame = NSRect(x: 0, y: y, width: width, height: grid.fittingHeight)
            y += grid.fittingHeight + 10
        }
        y += title(.plainColor, at: y) + 2
        colorDots.frame = NSRect(x: 0, y: y, width: width, height: colorDots.fittingHeight)
        y += colorDots.fittingHeight + 12

        y += title(.padding, at: y) + 4
        paddingSlider.frame = NSRect(x: m, y: y, width: full, height: sliderHeight)
        y += sliderHeight + 12

        let right = m + column + columnGap
        y += title(.inset, at: y) + 4
        insetSlider.frame = NSRect(x: m, y: y, width: column, height: sliderHeight)
        let box = autoBalanceBox.fittingSize
        autoBalanceBox.frame = NSRect(x: right, y: (y + (sliderHeight - box.height) / 2).rounded(), width: min(box.width, column),
                                      height: box.height)
        y += sliderHeight + 12

        _ = title(.shadow, at: y)
        y += title(.corners, x: right, at: y) + 4
        shadowSlider.frame = NSRect(x: m, y: y, width: column, height: sliderHeight)
        cornersSlider.frame = NSRect(x: right, y: y, width: column, height: sliderHeight)
        y += sliderHeight + 14

        y += title(.alignment, at: y) + 6
        alignmentGrid.frame = NSRect(x: m, y: y, width: AlignmentGrid.side, height: AlignmentGrid.side)
        y += AlignmentGrid.side + 14

        y += title(.ratio, at: y) + 6
        ratioPill.frame = NSRect(x: m, y: y, width: max(ratioPill.naturalWidth, 96), height: pill)
        y += pill + 16
        return y
    }

    /// Scrolls to the top or the bottom (renders).
    func scroll(toBottom: Bool) {
        layoutSubtreeIfNeeded()
        let y = toBottom ? max(content.frame.height - scrollView.contentSize.height, 0) : 0
        scrollView.contentView.scroll(to: NSPoint(x: 0, y: y))
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }
}

/// The panel's scrolling content, laid out from the top.
private final class PanelContent: NSView {
    override var isFlipped: Bool { true }
}

/// The hairline along the panel's right edge.
private final class PanelEdge: NSView {
    override func draw(_ dirtyRect: NSRect) {
        NSColor.separatorColor.setFill()
        bounds.fill()
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
