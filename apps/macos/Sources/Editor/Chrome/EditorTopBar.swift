import AppKit

@MainActor
protocol EditorTopBarDelegate: AnyObject {
    func topBarChoseTool(_ tool: Tool)
    /// .crop, .addScreenshot, .background
    func topBarTogglePanel(_ panel: EditorPanel)
    /// One case per option, carrying the new value.
    func topBarChanged(_ change: StyleChange)
    func topBarSaveAs()
    func topBarDone()
}

/// The editor's top bar, in the window's title bar beside the traffic
/// lights: panel buttons, the tool strip, the chosen tool's option pills,
/// then "Save As…" and "Done" at the right edge. Empty parts drag the
/// window.
@MainActor
final class EditorTopBar: NSView {
    weak var delegate: EditorTopBarDelegate?
    /// Crop mode's controls report here.
    weak var cropDelegate: CropControlsDelegate?
    /// Height when the traffic lights cannot be read.
    static let defaultHeight: CGFloat = 52
    static let edgeInset: CGFloat = 13
    /// From the last button to the window's edge.
    static let trailingInset: CGFloat = 9

    let strip = ToolStripView()
    private(set) var panelButtons: [EditorPanel: PillButton] = [:]
    let colorPill = ColorPill()
    let strokePill = MenuPill(name: String(localized: .editorStrokeWidth))
    let fontSizePill = MenuPill(name: String(localized: .editorFontSize))
    /// Where the colours the user keeps are stored; none, no "My Colors".
    weak var favorites: FavoriteColorKeeping?
    let textStylePill = MenuPill(name: String(localized: .editorTextStyle))
    let arrowStylePill = MenuPill(name: String(localized: .editorArrowStyle))
    let counterStylePill = MenuPill(name: String(localized: .editorNumbering))
    let redactionStylePill = MenuPill(name: String(localized: .editorRedactionStyle))
    let spotlightFormPill = MenuPill(name: String(localized: .editorSpotlightShape))
    let lockButton = PillButton(name: String(localized: .editorDrawOver), parts: [], square: true)
    let redactionStrengthPill = SliderPill(name: String(localized: .editorStrength), range: 0...1, defaultValue: 0)
    let spotlightStrengthPill = SliderPill(name: String(localized: .editorDimming), range: EditorTopBar.spotlightRange,
                                           defaultValue: Double(spotlightDefaultStrength()))
    let saveAsButton = PillButton(name: String(localized: .editorSaveAs), parts: [.text(String(localized: .editorSaveAs))])
    let doneButton = PillButton(name: String(localized: .commonDone), parts: [.text(String(localized: .commonDone))], accent: true)

    // Crop mode, in place of the strip and the options.
    let aspectPill = MenuPill(name: String(localized: .editorAspectRatio))
    let widthField = FieldPill(name: String(localized: .editorWidth), glass: false)
    let swapButton = PillButton(name: String(localized: .editorSwapSides),
                                parts: Icon.image(.swap, String(localized: .editorSwapSides)).map { [.image($0)] } ?? [], square: true, glass: false)
    let heightField = FieldPill(name: String(localized: .editorHeight), glass: false)
    let canvasFillPill = ColorPill(name: String(localized: .editorCanvasFill))
    let rotateButton = PillButton(name: String(localized: .editorRotateLeft), parts: Icon.image(.rotate, String(localized: .editorRotateLeft)).map { [.image($0)] } ?? [],
                                  square: true)
    let flipButton = PillButton(name: String(localized: .editorFlip), parts: Icon.image(.flip, String(localized: .editorFlip)).map { [.image($0)] } ?? [], square: true)
    let imageSizeLabel = LabelPill(text: String(localized: .editorImageSizeLabel))
    let imageSizePill = MenuPill(name: String(localized: .editorImageSize))
    /// Between the size fields and fill, and Rotate and Flip; between those
    /// and Image size.
    let cropDividers = [BarDivider(), BarDivider()]
    let cancelButton = PillButton(name: String(localized: .commonCancel), parts: [.text(String(localized: .commonCancel))])
    let cropButton = PillButton(name: String(localized: .editorCrop), parts: [.text(String(localized: .editorCrop))], accent: true)
    static let imageScales: [(title: String, scale: Float)] = [("100%", 1), ("75%", 0.75), ("50%", 0.5), ("25%", 0.25)]
    static let cropAspects: [(title: String, choice: CropAspectChoice)] = [
        (String(localized: .editorFreeform), .freeform), (String(localized: .settingsOptionOriginal), .original), ("1:1", .ratio(1, 1)), ("4:3", .ratio(4, 3)), ("5:4", .ratio(5, 4)), ("3:2", .ratio(3, 2)),
        ("16:9", .ratio(16, 9)), ("9:16", .ratio(9, 16)), (String(localized: .editorCustomRatio), .custom),
    ]
    private let background = Glass.barBackground()
    private let separator = SeparatorLine()

    /// The core's range for a spotlight's dimming.
    static let spotlightRange: ClosedRange<Double> = 0.2...0.9

    private(set) var state: EditorChromeState?
    /// The left edge of the content; nil reads it from the traffic lights.
    var leadingInsetOverride: CGFloat? { didSet { needsLayout = true } }
    /// True when the window is too narrow for "Save As…" in words.
    private(set) var savesAsIcon = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        addSubview(background)
        addSubview(separator)
        let panels: [(EditorPanel, Icon.Role, String)] = [(.crop, .crop, String(localized: .editorCrop)), (.addScreenshot, .addScreenshot, String(localized: .editorAddScreenshot)),
                                                          (.background, .background, String(localized: .backgroundTitle))]
        for (panel, role, name) in panels {
            let button = PillButton(name: name, parts: Icon.image(role, name).map { [.image($0)] } ?? [], square: true)
            button.onPress = { [weak self] in self?.delegate?.topBarTogglePanel(panel) }
            panelButtons[panel] = button
            addSubview(button)
        }
        strip.onChoose = { [weak self] tool in self?.delegate?.topBarChoseTool(tool) }
        addSubview(strip)
        for option in Self.allOptions { addSubview(pill(for: option)) }
        for view in cropControls { addSubview(view) }
        for divider in cropDividers { addSubview(divider) }
        swapButton.fixedWidth = 22
        for field in [widthField, heightField] {
            field.isWell = true
            field.wellFill = ChromeDrawing.barFieldWell
            field.textInset = ChromeDrawing.sizeFieldTextInset
            field.field.font = Typography.sizeField
        }
        aspectPill.body.minimumWidth = 115
        aspectPill.body.padding = 10
        aspectPill.body.chevronInset = 8
        addSubview(saveAsButton)
        addSubview(doneButton)
        doneButton.body.keyEquivalent = "\r"
        doneButton.body.keyEquivalentModifierMask = [.command]
        doneButton.body.toolTip = String(localized: .editorDoneHint)
        saveAsButton.onPress = { [weak self] in self?.delegate?.topBarSaveAs() }
        doneButton.onPress = { [weak self] in self?.delegate?.topBarDone() }
        wireOptions()
        wireCrop()
        setAccessibilityElement(true)
        setAccessibilityRole(.toolbar)
        setAccessibilityLabel(String(localized: .editorAnnotate))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    static let allOptions: [ToolOption] = [.color, .strokeWidth, .fontSize, .textStyle, .arrowStyle, .counterStyle,
                                           .redactionStyle, .redactionStrength, .spotlightForm, .spotlightStrength, .lock]

    func pill(for option: ToolOption) -> Pill {
        switch option {
        case .color: colorPill
        case .strokeWidth: strokePill
        case .fontSize: fontSizePill
        case .textStyle: textStylePill
        case .arrowStyle: arrowStylePill
        case .counterStyle: counterStylePill
        case .redactionStyle: redactionStylePill
        case .redactionStrength: redactionStrengthPill
        case .spotlightForm: spotlightFormPill
        case .spotlightStrength: spotlightStrengthPill
        case .lock: lockButton
        }
    }

    /// The option pills on show, left to right, after a narrow window
    /// dropped what does not fit.
    var visiblePills: [ToolOption] {
        (state?.options ?? []).filter { !pill(for: $0).isHidden }
    }

    /// The panel buttons on show, left to right.
    var visiblePanels: [EditorPanel] {
        EditorPanel.allCases.filter { panelButtons[$0]?.isHidden == false }
    }

    // MARK: State

    func update(_ state: EditorChromeState) {
        self.state = state
        strip.chosen = EditorTools.strip.contains { $0.tool == state.tool } ? state.tool : nil
        for (panel, button) in panelButtons {
            button.isHidden = !state.availablePanels.contains(panel)
            button.isLit = state.litPanels.contains(panel)
        }
        let style = state.style
        colorPill.update(color: EditorPalette.color(style.color), name: EditorPalette.name(for: style.color))
        colorPill.showsName = state.colorNames
        strokePill.shown = [.image(Icon.strokeSample(width: CGFloat(style.strokeWidth), Self.points(style.strokeWidth)))]
        fontSizePill.shown = [.text(Self.points(style.fontSize))]
        textStylePill.shown = Self.image(Self.textStyles.first { $0.style == style.textStyle }?.role ?? .textPlain, String(localized: .editorTextStyle))
        arrowStylePill.shown = Self.image(Self.arrowStyles.first { $0.style == style.arrowStyle }?.role ?? .arrowStraight, String(localized: .editorArrowStyle))
        counterStylePill.shown = [.text(Self.counterStyles.first { $0.style == style.counterStyle }?.short ?? "123..")]
        let redaction = EditorTools.redactionStyles.first { $0.style == state.redaction } ?? EditorTools.redactionStyles[0]
        redactionStylePill.shown = Icon.image(redaction.role, redaction.name).map { [.image($0)] } ?? [.text(redaction.name)]
        redactionStylePill.body.setAccessibilityValue(redaction.name)
        spotlightFormPill.shown = Self.image(Self.spotlightForms.first { $0.form == state.spotlightForm }?.role ?? .formRoundedRect,
                                             String(localized: .editorSpotlightShape))
        let lockHint = state.drawsOver ? String(localized: .editorLockClosedHint) : String(localized: .editorLockOpenHint)
        lockButton.body.parts = Self.image(state.drawsOver ? .padlockClosed : .padlockOpen, lockHint)
        lockButton.body.toolTip = lockHint
        lockButton.body.setAccessibilityValue(state.drawsOver ? 1 : 0)
        redactionStrengthPill.value = style.effectStrength
        spotlightStrengthPill.value = state.spotlightStrength
        saveAsButton.isEnabled = state.canFinish
        doneButton.isEnabled = state.canFinish
        if let crop = state.crop {
            aspectPill.shown = [.text(Self.title(of: crop))]
            showCropValues()
            canvasFillPill.update(color: EditorPalette.color(crop.fill), name: EditorPalette.name(for: crop.fill))
            imageSizePill.shown = [.text(Self.sizeText(crop.finalWidth, crop.finalHeight))]
        }
        needsLayout = true
    }

    // MARK: Crop mode

    /// True in crop mode: the crop controls replace the tools.
    var isCropping: Bool { state?.crop != nil }

    /// What the aspect popup reads.
    static func title(of crop: CropChromeState) -> String {
        if crop.isCustom { return String(localized: .editorCustom) }
        switch crop.aspect {
        case .freeform: return String(localized: .editorFreeform)
        case .original: return String(localized: .settingsOptionOriginal)
        case .ratio(let w, let h): return "\(w):\(h)"
        }
    }

    /// What the Image size pill reads: "890 × 572 px".
    static func sizeText(_ width: UInt32, _ height: UInt32) -> String {
        "\(width) × \(height) px"
    }

    /// The Image size menu: the presets, the current one ticked, then
    /// "Custom…" (ticked for any other scale).
    func imageSizeMenu() -> NSMenu {
        let scale = state?.crop?.outputScale ?? 1
        let menu = NSMenu()
        menu.autoenablesItems = false
        var matched = false
        for entry in Self.imageScales {
            let chosen = abs(entry.scale - scale) < 0.0005
            matched = matched || chosen
            menu.addItem(ActionMenuItem(title: entry.title, checked: chosen) { [weak self] in
                self?.cropDelegate?.cropSetImageScale(entry.scale)
            })
        }
        menu.addItem(.separator())
        menu.addItem(ActionMenuItem(title: String(localized: .editorCustomEllipsis), checked: !matched) { [weak self] in self?.cropDelegate?.cropCustomImageSize() })
        return menu
    }

    /// A whole number above zero, or nil: empty, zero, negative, not a
    /// number. Digits past what fits are the largest number (clamped later).
    static func parseCropValue(_ text: String) -> UInt32? {
        let digits = text.trimmingCharacters(in: .whitespaces)
        guard !digits.isEmpty, digits.unicodeScalars.allSatisfy({ ("0"..."9").contains($0) }) else { return nil }
        let value = UInt32(digits) ?? UInt32.max
        return value > 0 ? value : nil
    }

    /// The fields show the state's values; one being typed in keeps its text
    /// unless `force`.
    func showCropValues(force: Bool = false) {
        guard let crop = state?.crop else { return }
        widthField.show(String(crop.width), force: force)
        heightField.show(String(crop.height), force: force)
    }

    /// True while a crop field has the keyboard.
    var isEditingCropField: Bool { widthField.isEditing || heightField.isEditing }

    /// Commits a crop field being typed in, as leaving it would.
    func commitCropField() {
        for field in [widthField, heightField] where field.isEditing { field.commit() }
    }

    private func wireCrop() {
        aspectPill.makeMenu = { [weak self] in
            guard let self else { return NSMenu() }
            let current = self.state?.crop
            let menu = NSMenu()
            menu.autoenablesItems = false
            for (i, entry) in Self.cropAspects.enumerated() {
                if i == 2 || i == Self.cropAspects.count - 1 { menu.addItem(.separator()) }
                menu.addItem(ActionMenuItem(title: entry.title, checked: current.map { Self.isChosen(entry.choice, in: $0) } ?? false) {
                    [weak self] in self?.cropDelegate?.cropChoseAspect(entry.choice)
                })
            }
            return menu
        }
        for (field, which) in [(widthField, CropField.width), (heightField, CropField.height)] {
            field.onCommit = { [weak self] text in self?.cropFieldCommitted(text, in: which) }
            field.onReturn = { [weak self] in self?.cropDelegate?.cropFieldsDone() }
            field.onCancel = { [weak self] in
                self?.showCropValues(force: true)
                self?.cropDelegate?.cropCancel()
            }
        }
        swapButton.onPress = { [weak self] in
            self?.commitCropField()
            self?.cropDelegate?.cropSwap()
        }
        cancelButton.onPress = { [weak self] in self?.cropDelegate?.cropCancel() }
        cropButton.onPress = { [weak self] in
            self?.commitCropField()
            self?.cropDelegate?.cropApply()
        }
        widthField.field.nextKeyView = heightField.field
        canvasFillPill.onPress = { [weak self] in
            guard let self else { return }
            ScreenPresence.show(ColorPopover.make(self.makeCanvasFillPalette()) { [weak self] in
                self?.makeCanvasFillPicker() ?? ColorPickerView(current: EditorPalette.red, store: nil)
            }, below: self.canvasFillPill)
        }
        rotateButton.body.toolTip = String(localized: .editorRotateLeft)
        rotateButton.onPress = { [weak self] in self?.cropDelegate?.cropRotate() }
        flipButton.body.toolTip = String(localized: .editorFlipHint)
        flipButton.onPress = { [weak self] in
            let vertical = NSApp.currentEvent?.modifierFlags.contains(.option) ?? false
            self?.cropDelegate?.cropFlip(vertical: vertical)
        }
        imageSizePill.makeMenu = { [weak self] in self?.imageSizeMenu() ?? NSMenu() }
    }

    /// The palette the canvas fill pill opens.
    func makeCanvasFillPalette() -> ColorPaletteView {
        let palette = ColorPaletteView(current: state?.crop?.fill ?? FfiColor(r: 0, g: 0, b: 0, a: 255),
                                       showsNames: state?.colorNames ?? false)
        palette.onChoose = { [weak self] color in self?.cropDelegate?.cropSetFill(color) }
        return palette
    }

    /// The picker the canvas fill palette grows into.
    func makeCanvasFillPicker() -> ColorPickerView {
        let picker = ColorPickerView(current: state?.crop?.fill ?? FfiColor(r: 0, g: 0, b: 0, a: 255), store: favorites)
        picker.onChoose = { [weak self] color in self?.cropDelegate?.cropSetFill(color) }
        return picker
    }

    private static func isChosen(_ choice: CropAspectChoice, in crop: CropChromeState) -> Bool {
        switch (choice, crop.aspect) {
        case (.custom, _): return crop.isCustom
        case (.freeform, .freeform), (.original, .original): return true
        case (.ratio(let a, let b), .ratio(let w, let h)): return !crop.isCustom && a == w && b == h
        default: return false
        }
    }

    /// Applies a typed value; anything else, and whatever the editor made of
    /// it (a size clamped to the image), shows as the value now applied.
    private func cropFieldCommitted(_ text: String, in field: CropField) {
        if let value = Self.parseCropValue(text) { cropDelegate?.cropTyped(value, in: field) }
        showCropValues(force: true)
    }

    /// "18 pt", "22.5 pt".
    static func points(_ value: Float) -> String {
        value.rounded() == value ? "\(Int(value)) pt" : String(format: "%.1f pt", value)
    }

    private static func image(_ role: Icon.Role, _ label: String) -> [PillPart] {
        Icon.image(role, label).map { [.image($0)] } ?? [.text(label)]
    }

    static let textStyles: [(style: TextStyle, title: String, role: Icon.Role)] = [
        (.plain, String(localized: .editorTextPlain), .textPlain), (.rounded, String(localized: .editorTextRounded), .textRounded),
        (.outlined, String(localized: .editorTextOutlined), .textOutlined), (.monospaced, String(localized: .editorTextMonospaced), .textMonospaced),
        (.boxed, String(localized: .editorTextBoxed), .textBoxed), (.monospacedBoxed, String(localized: .editorTextMonospacedBoxed), .textMonospacedBoxed),
        (.roundedBoxed, String(localized: .editorTextRoundedBoxed), .textRoundedBoxed),
    ]
    /// The styles on offer. A straight arrow, from an older document or
    /// version, keeps its look and has no row.
    static let arrowStyles: [(style: ArrowStyle, title: String, role: Icon.Role)] = [
        (.tapered, String(localized: .editorArrowStandard), .arrowTapered), (.fancy, String(localized: .editorArrowFancy), .arrowFancy),
        (.curved, String(localized: .editorArrowCurved), .arrowCurved), (.double, String(localized: .editorArrowDouble), .arrowDouble),
    ]
    /// `short` is on the pill, `title` in the menu.
    static let counterStyles: [(style: CounterStyle, short: String, title: String, name: String)] = [
        (.numbers, "123..", "1, 2, 3, 4 …", String(localized: .editorNumbers)),
        (.upperLetters, "ABC..", "A, B, C, D …", String(localized: .editorCapitalLetters)),
        (.roman, "I, II..", "I, II, III, IV …", String(localized: .editorRomanNumerals)),
        (.lowerLetters, "abc..", "a, b, c, d …", String(localized: .editorSmallLetters)),
    ]
    static let spotlightForms: [(form: SpotlightForm, title: String, role: Icon.Role)] = [
        (.rect, String(localized: .toolRectangle), .formRect), (.roundedRect, String(localized: .editorRoundedRectangle), .formRoundedRect), (.ellipse, String(localized: .toolEllipse), .formEllipse),
    ]

    private func changed(_ change: StyleChange) { delegate?.topBarChanged(change) }

    private func wireOptions() {
        colorPill.onPress = { [weak self] in
            guard let self else { return }
            ScreenPresence.show(ColorPopover.make(self.makeColorPalette()) { [weak self] in
                self?.makeColorPicker() ?? ColorPickerView(current: EditorPalette.red, store: nil)
            }, below: self.colorPill)
        }
        strokePill.makeMenu = { [weak self] in
            self?.sampleMenu(strokeWidths().map { width in
                (Self.points(width), Icon.strokeSample(width: CGFloat(width), Self.points(width)),
                 self?.state?.style.strokeWidth == width, StyleChange.strokeWidth(width))
            }, named: false) ?? NSMenu()
        }
        fontSizePill.makeMenu = { [weak self] in
            let sizes = fontSizes()
            return self?.sampleMenu(sizes.enumerated().map { step, size in
                (Self.points(size), MenuSample.fontSize(step: step, of: sizes.count, Self.points(size)), self?.state?.style.fontSize == size, StyleChange.fontSize(size))
            }) ?? NSMenu()
        }
        textStylePill.makeMenu = { [weak self] in
            self?.sampleMenu(Self.textStyles.map { entry in
                (entry.title, MenuSample.text(entry.style, entry.title), self?.state?.style.textStyle == entry.style,
                 StyleChange.textStyle(entry.style))
            }) ?? NSMenu()
        }
        arrowStylePill.makeMenu = { [weak self] in
            self?.sampleMenu(Self.arrowStyles.map { entry in
                (entry.title, MenuSample.arrow(entry.style, entry.title), self?.state?.style.arrowStyle == entry.style,
                 StyleChange.arrowStyle(entry.style))
            }) ?? NSMenu()
        }
        counterStylePill.makeMenu = { [weak self] in
            self?.counterMenu() ?? NSMenu()
        }
        redactionStylePill.makeMenu = { [weak self] in
            self?.sampleMenu(EditorTools.redactionStyles.map { entry in
                (entry.name, Icon.image(entry.role, entry.name), self?.state?.redaction == entry.style, StyleChange.redactionStyle(entry.style))
            }) ?? NSMenu()
        }
        spotlightFormPill.makeMenu = { [weak self] in
            self?.sampleMenu(Self.spotlightForms.map { entry in
                (entry.title, Icon.image(entry.role, entry.title), self?.state?.spotlightForm == entry.form,
                 StyleChange.spotlightForm(entry.form))
            }, named: false) ?? NSMenu()
        }
        lockButton.onPress = { [weak self] in
            guard let self, let state = self.state else { return }
            self.changed(.drawsOver(!state.drawsOver))
        }
        redactionStrengthPill.onChange = { [weak self] value in self?.changed(.redactionStrength(value)) }
        spotlightStrengthPill.onChange = { [weak self] value in self?.changed(.spotlightStrength(value)) }
    }

    /// A menu of samples, the current one bright and the others dim, with
    /// no ticks; without names where the samples say it all.
    private func sampleMenu(_ entries: [(name: String, sample: NSImage?, current: Bool, change: StyleChange)], named: Bool = true) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.showsStateColumn = false
        for entry in entries {
            let sample = entry.current ? entry.sample : entry.sample.map { MenuSample.dimmed($0) }
            let item = ActionMenuItem(title: entry.name, image: sample, checked: entry.current, showsTitle: named) { [weak self] in
                self?.changed(entry.change)
            }
            item.onStateImage = nil
            menu.addItem(item)
        }
        return menu
    }

    /// The numbering styles, the number to start from, and the sizes (each
    /// is a stroke width's, so the two stay in step).
    private func counterMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        for entry in Self.counterStyles {
            let item = ActionMenuItem(title: entry.title, checked: state?.style.counterStyle == entry.style) { [weak self] in
                self?.changed(.counterStyle(entry.style))
            }
            item.setAccessibilityLabel(entry.name)
            menu.addItem(item)
        }
        menu.addItem(.separator())
        let start = NSMenuItem(title: String(localized: .editorStartingNumber), action: nil, keyEquivalent: "")
        let row = StartingNumberRow(number: state?.nextNumber ?? 1)
        row.onChange = { [weak self] number in self?.changed(.nextNumber(number)) }
        row.onReturn = { [weak menu] in menu?.cancelTracking() }
        start.view = row
        menu.addItem(start)
        menu.addItem(.separator())
        let sizes = NSMenu()
        sizes.autoenablesItems = false
        for (size, width) in zip(counterSizes(), strokeWidths()) {
            sizes.addItem(ActionMenuItem(title: Self.points(size), checked: state?.style.strokeWidth == width) { [weak self] in
                self?.changed(.strokeWidth(width))
            })
        }
        let size = NSMenuItem(title: String(localized: .editorCounterSize), action: nil, keyEquivalent: "")
        size.submenu = sizes
        menu.addItem(size)
        return menu
    }

    /// The palette the colour pill opens, for the current colour.
    func makeColorPalette() -> ColorPaletteView {
        let palette = ColorPaletteView(current: state?.style.color ?? EditorPalette.red,
                                       showsNames: state?.colorNames ?? false)
        palette.onChoose = { [weak self] color in self?.changed(.color(color)) }
        return palette
    }

    /// The picker the colour palette grows into.
    func makeColorPicker() -> ColorPickerView {
        let picker = ColorPickerView(current: state?.style.color ?? EditorPalette.red, store: favorites)
        picker.onChoose = { [weak self] color in self?.changed(.color(color)) }
        return picker
    }

    /// "Arrow (A)" on a tool's segment; Crop's on its panel button.
    func setToolTip(_ text: String, for tool: Tool) {
        if tool == .crop {
            panelButtons[.crop]?.body.toolTip = text
        } else {
            strip.segment(for: tool)?.toolTip = text
        }
    }

    func toolTip(for tool: Tool) -> String? {
        tool == .crop ? panelButtons[.crop]?.body.toolTip : strip.segment(for: tool)?.toolTip
    }

    // MARK: Layout

    /// The bar's height in `window`: twice the distance from the window's
    /// top to the traffic lights' middle, so they sit centred in it.
    static func height(fittingTrafficLightsOf window: NSWindow) -> CGFloat {
        guard let zoom = window.standardWindowButton(.zoomButton), zoom.superview != nil,
              !window.styleMask.contains(.fullScreen) else { return defaultHeight }
        let frame = zoom.convert(zoom.bounds, to: nil)
        let height = ((window.frame.height - frame.midY) * 2).rounded()
        return (40...80).contains(height) ? height : defaultHeight
    }

    /// 13 points right of the zoom button; 13 from the edge when the
    /// traffic lights are not there (full screen, no window).
    var leadingInset: CGFloat {
        if let leadingInsetOverride { return leadingInsetOverride }
        guard let window, !window.styleMask.contains(.fullScreen),
              let zoom = window.standardWindowButton(.zoomButton), !zoom.isHidden, zoom.superview != nil else {
            return Self.edgeInset
        }
        let frame = zoom.convert(zoom.bounds, to: self)
        return max(Self.edgeInset, (frame.maxX + Self.edgeInset).rounded())
    }

    override func layout() {
        super.layout()
        background.frame = bounds
        let scale = window?.backingScaleFactor ?? 2
        separator.frame = NSRect(x: 0, y: 0, width: bounds.width, height: 1 / scale)
        let height = ChromeDrawing.barPillHeight
        let y = ((bounds.height - height) / 2).rounded()
        var x = leadingInset

        let panels = visiblePanels
        let cropping = isCropping
        // Where the window is too narrow for the strip at its smallest
        // beside the panel buttons, they close up: 4 apart, 8 before it.
        let count = CGFloat(panels.count)
        let smallestRow = (ToolStripView.compactSegmentWidth - 4) * CGFloat(strip.segments.count) + 12
            + ChromeDrawing.glyphButtonWidth + ChromeDrawing.barPillGap + doneButton.naturalWidth
        let gap = ChromeDrawing.barPillGap, group = ChromeDrawing.barGroupGap
        let spread = count * ChromeDrawing.glyphButtonWidth + max(0, count - 1) * gap + group
        let tight = !cropping && panels.count > 1 && bounds.width - Self.trailingInset - (x + spread) < smallestRow
        let (between, after): (CGFloat, CGFloat) = tight ? (4, 8) : (gap, cropping ? 10 : group)
        for panel in panels {
            panelButtons[panel]?.frame = NSRect(x: x, y: y, width: ChromeDrawing.glyphButtonWidth, height: height)
            x += ChromeDrawing.glyphButtonWidth + between
        }
        if !panels.isEmpty { x += after - between }

        for view in [strip, saveAsButton, doneButton] as [NSView] { view.isHidden = cropping }
        for view in cropControls { view.isHidden = !cropping }
        for divider in cropDividers { divider.isHidden = !cropping }
        if cropping {
            for option in Self.allOptions { pill(for: option).isHidden = true }
            layoutCrop(from: x, y: y)
            return
        }

        // The right edge: Done, then Save As; these and the strip always stay.
        let right = bounds.width - Self.trailingInset
        let doneWidth = doneButton.naturalWidth
        let wordsWidth = saveAsButton.body.padding * 2 + ChromeDrawing.width(of: [.text(String(localized: .editorSaveAs))], font: saveAsButton.body.wordFont)
        func fixedWidth(segment: CGFloat, icon: Bool) -> CGFloat {
            segment * CGFloat(strip.segments.count) + 12 + (icon ? ChromeDrawing.glyphButtonWidth : wordsWidth) + gap + doneWidth
        }
        let room = right - x
        var segment = ToolStripView.segmentWidth
        savesAsIcon = fixedWidth(segment: segment, icon: false) > room
        if savesAsIcon, fixedWidth(segment: segment, icon: true) > room {
            let spare = room - fixedWidth(segment: 0, icon: true)
            segment = max(ToolStripView.compactSegmentWidth - 4, (spare / CGFloat(strip.segments.count)).rounded(.down))
        }
        updateSaveAsFace()
        strip.segmentWidth = segment
        let stripHeight = ChromeDrawing.toolStripHeight
        strip.frame = NSRect(x: x, y: ((bounds.height - stripHeight) / 2).rounded(), width: strip.naturalWidth, height: stripHeight)
        x = strip.frame.maxX + 12

        let doneFrame = NSRect(x: right - doneWidth, y: y, width: doneWidth, height: height)
        let saveAsWidth = saveAsButton.naturalWidth
        let saveAsFrame = NSRect(x: doneFrame.minX - gap - saveAsWidth, y: y, width: saveAsWidth, height: height)
        doneButton.frame = doneFrame
        saveAsButton.frame = saveAsFrame

        // Option pills, left to right, while they fit before Save As; the
        // rest are dropped from the right.
        let shown = state?.options ?? []
        let limit = saveAsFrame.minX - 12
        var fits = true
        for option in Self.allOptions where !shown.contains(option) { pill(for: option).isHidden = true }
        for option in shown {
            let pill = pill(for: option)
            let width = pill.naturalWidth
            fits = fits && x + width <= limit
            pill.isHidden = !fits
            if fits {
                pill.frame = NSRect(x: x, y: y, width: width, height: height)
                x += width + gap
            }
        }
    }

    /// What a line between two groups of crop controls takes, itself in the middle.
    static let cropDividerRoom: CGFloat = 41

    /// The crop controls, left to right.
    var cropControls: [Pill] {
        [aspectPill, widthField, swapButton, heightField, canvasFillPill, rotateButton, flipButton, imageSizeLabel, imageSizePill,
         cancelButton, cropButton]
    }

    /// Crop mode: aspect popup, width, swap, height, the canvas fill; a
    /// divider; Rotate and Flip; a divider; "Image size:" and its pill;
    /// Cancel and Crop at the right. Where the window is too narrow the
    /// label goes first, then the fields, the size pill, the fill, Rotate
    /// and Flip, and last the popup.
    private func layoutCrop(from start: CGFloat, y: CGFloat) {
        let height = ChromeDrawing.barPillHeight
        let right = bounds.width - Self.trailingInset
        let cropWidth = cropButton.naturalWidth
        cropButton.frame = NSRect(x: right - cropWidth, y: y, width: cropWidth, height: height)
        let cancelWidth = cancelButton.naturalWidth
        cancelButton.frame = NSRect(x: cropButton.frame.minX - 10 - cancelWidth, y: y, width: cancelWidth, height: height)
        let limit = cancelButton.frame.minX - 12

        // Groups left to right; a divider stands before the turn and size
        // sections when something shows on both sides of it.
        let groups: [[(Pill, CGFloat)]] = [
            [(aspectPill, 13)], [(widthField, 4), (swapButton, 4), (heightField, 18)], [(canvasFillPill, 12)],
            [(rotateButton, 10), (flipButton, 12)], [(imageSizeLabel, 10)], [(imageSizePill, 12)],
        ]
        let section = [0, 0, 0, 1, 2, 2]
        // Dropped first to last.
        let dropOrder = [4, 1, 5, 2, 3, 0]
        func width(of group: [(Pill, CGFloat)]) -> CGFloat { group.reduce(0) { $0 + $1.0.naturalWidth + $1.1 } }
        func needed(_ shown: Set<Int>) -> CGFloat {
            var total: CGFloat = 0
            var previousSection: Int?
            for i in groups.indices where shown.contains(i) {
                if let previousSection, previousSection != section[i] { total += Self.cropDividerRoom - 12 }
                previousSection = section[i]
                total += width(of: groups[i])
            }
            return total - 12
        }
        var shown = Set(groups.indices)
        for i in dropOrder where start + needed(shown) > limit { shown.remove(i) }

        var x = start
        var previousSection: Int?
        var dividers = cropDividers.makeIterator()
        for divider in cropDividers { divider.isHidden = true }
        for (i, group) in groups.enumerated() {
            let visible = shown.contains(i)
            if visible, let previousSection, previousSection != section[i], let divider = dividers.next() {
                x -= 12
                divider.isHidden = false
                divider.frame = NSRect(x: x, y: y, width: Self.cropDividerRoom, height: height)
                x += Self.cropDividerRoom
            }
            if visible { previousSection = section[i] }
            for (pill, gap) in group {
                pill.isHidden = !visible
                guard visible else { continue }
                let sunk = pill is FieldPill ? (height - ChromeDrawing.barFieldSize.height) / 2 : 0
                pill.frame = NSRect(x: x, y: y, width: pill.naturalWidth, height: height).insetBy(dx: 0, dy: sunk)
                x += pill.naturalWidth + gap
            }
        }
    }

    private func updateSaveAsFace() {
        let parts: [PillPart] = savesAsIcon ? (Icon.image(.save, String(localized: .editorSaveAs)).map { [.image($0)] } ?? []) : [.text(String(localized: .editorSaveAs))]
        saveAsButton.fixedWidth = savesAsIcon ? ChromeDrawing.glyphButtonWidth : nil
        saveAsButton.body.parts = parts
    }

    // MARK: Window dragging

    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        if event.clickCount == 2 {
            Self.titleBarDoubleClick(window)
        } else {
            window.performDrag(with: event)
        }
    }

    /// What a double-click on a title bar does (System Settings › Desktop
    /// & Dock).
    static func titleBarDoubleClick(_ window: NSWindow) {
        switch UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") {
        case "Minimize": window.performMiniaturize(nil)
        case "None": break
        default: window.performZoom(nil)
        }
    }
}

/// A hairline along the bar's bottom edge.
private final class SeparatorLine: NSView {
    override func draw(_ dirtyRect: NSRect) {
        NSColor.separatorColor.setFill()
        bounds.fill()
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
