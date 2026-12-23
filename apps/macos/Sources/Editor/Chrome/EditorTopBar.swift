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
    static let edgeInset: CGFloat = 12

    let strip = ToolStripView()
    private(set) var panelButtons: [EditorPanel: PillButton] = [:]
    let colorPill = ColorPill()
    let strokePill = MenuPill(name: "Stroke Width")
    let fontSizePill = MenuPill(name: "Font Size")
    let textStylePill = MenuPill(name: "Text Style")
    let arrowStylePill = MenuPill(name: "Arrow Style")
    let counterStylePill = MenuPill(name: "Numbering")
    let redactionStylePill = MenuPill(name: "Redaction Style")
    let spotlightFormPill = MenuPill(name: "Spotlight Shape")
    let fillPill = PillButton(name: "Fill", parts: [])
    let redactionStrengthPill = SliderPill(name: "Strength", range: 0...1, defaultValue: 0)
    let spotlightStrengthPill = SliderPill(name: "Dimming", range: EditorTopBar.spotlightRange,
                                           defaultValue: Double(spotlightDefaultStrength()))
    let saveAsButton = PillButton(name: "Save As…", parts: [.text("Save As…")])
    let doneButton = PillButton(name: "Done", parts: [.text("Done")], accent: true)

    // Crop mode, in place of the strip and the options.
    let aspectPill = MenuPill(name: "Aspect Ratio")
    let widthField = FieldPill(name: "Width")
    let swapButton = PillButton(name: "Swap Width and Height",
                                parts: Icon.image(.swap, "Swap Width and Height").map { [.image($0)] } ?? [], square: true)
    let heightField = FieldPill(name: "Height")
    let canvasFillPill = ColorPill(name: "Canvas Fill")
    let rotateButton = PillButton(name: "Rotate Left", parts: Icon.image(.rotate, "Rotate Left").map { [.image($0)] } ?? [],
                                  square: true)
    let flipButton = PillButton(name: "Flip", parts: Icon.image(.flip, "Flip").map { [.image($0)] } ?? [], square: true)
    let imageSizeLabel = LabelPill(text: "Image size:")
    let imageSizePill = MenuPill(name: "Image Size")
    /// Between the size fields and fill, and Rotate and Flip; between those
    /// and Image size.
    let cropDividers = [BarDivider(), BarDivider()]
    let cancelButton = PillButton(name: "Cancel", parts: [.text("Cancel")])
    let cropButton = PillButton(name: "Crop", parts: [.text("Crop")], accent: true)
    static let imageScales: [(title: String, scale: Float)] = [("100%", 1), ("75%", 0.75), ("50%", 0.5), ("25%", 0.25)]
    static let cropAspects: [(title: String, choice: CropAspectChoice)] = [
        ("Freeform", .freeform), ("Original", .original), ("1:1", .ratio(1, 1)), ("4:3", .ratio(4, 3)), ("3:2", .ratio(3, 2)),
        ("16:9", .ratio(16, 9)), ("9:16", .ratio(9, 16)), ("Custom Ratio…", .custom),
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
        let panels: [(EditorPanel, Icon.Role, String)] = [(.crop, .crop, "Crop"), (.addScreenshot, .addScreenshot, "Add Screenshot"),
                                                          (.background, .background, "Background")]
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
        addSubview(saveAsButton)
        addSubview(doneButton)
        doneButton.body.keyEquivalent = "\r"
        doneButton.body.keyEquivalentModifierMask = [.command]
        doneButton.body.toolTip = "Done (⌘↩)"
        saveAsButton.onPress = { [weak self] in self?.delegate?.topBarSaveAs() }
        doneButton.onPress = { [weak self] in self?.delegate?.topBarDone() }
        wireOptions()
        wireCrop()
        setAccessibilityElement(true)
        setAccessibilityRole(.toolbar)
        setAccessibilityLabel("Annotate")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    static let allOptions: [ToolOption] = [.color, .strokeWidth, .fontSize, .textStyle, .arrowStyle, .counterStyle,
                                           .redactionStyle, .redactionStrength, .spotlightForm, .spotlightStrength, .fill]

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
        case .fill: fillPill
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
        textStylePill.shown = Self.image(Self.textStyles.first { $0.style == style.textStyle }?.role ?? .textPlain, "Text Style")
        arrowStylePill.shown = Self.image(Self.arrowStyles.first { $0.style == style.arrowStyle }?.role ?? .arrowTapered, "Arrow Style")
        counterStylePill.shown = [.text(Self.counterStyles.first { $0.style == style.counterStyle }?.title ?? "123")]
        redactionStylePill.shown = [.text(EditorTools.redactionStyles.first { $0.style == state.redaction }?.name ?? "Pixelate")]
        spotlightFormPill.shown = Self.image(Self.spotlightForms.first { $0.form == state.spotlightForm }?.role ?? .formRoundedRect,
                                             "Spotlight Shape")
        fillPill.body.parts = Self.image(style.filled ? .filledEllipse : .ellipse, style.filled ? "Filled" : "Outline")
        fillPill.body.setAccessibilityValue(style.filled ? "Filled" : "Outline")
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
        if crop.isCustom { return "Custom" }
        switch crop.aspect {
        case .freeform: return "Freeform"
        case .original: return "Original"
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
        menu.addItem(ActionMenuItem(title: "Custom…", checked: !matched) { [weak self] in self?.cropDelegate?.cropCustomImageSize() })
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
            ScreenPresence.show(ColorPopover.make(self.makeCanvasFillPalette()), below: self.canvasFillPill)
        }
        rotateButton.body.toolTip = "Rotate Left"
        rotateButton.onPress = { [weak self] in self?.cropDelegate?.cropRotate() }
        flipButton.body.toolTip = "Flip (Option-click flips top to bottom)"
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
        palette.onOther = { [weak self] in
            guard let self else { return }
            let panel = NSColorPanel.shared
            panel.setTarget(self)
            panel.setAction(#selector(self.canvasFillPanelChanged(_:)))
            if let fill = self.state?.crop?.fill { panel.color = EditorPalette.color(fill) }
            ScreenPresence.showColorPanel()
        }
        return palette
    }

    @objc private func canvasFillPanelChanged(_ sender: NSColorPanel) {
        cropDelegate?.cropSetFill(EditorPalette.ffi(sender.color))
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
        (.plain, "Plain", .textPlain), (.outlined, "Outlined", .textOutlined), (.boxed, "Filled Label", .textBoxed),
    ]
    static let arrowStyles: [(style: ArrowStyle, title: String, role: Icon.Role)] = [
        (.tapered, "Tapered", .arrowTapered), (.straight, "Straight", .arrowStraight), (.double, "Double-Headed", .arrowDouble),
    ]
    static let counterStyles: [(style: CounterStyle, title: String, name: String)] = [
        (.numbers, "123", "Numbers"), (.upperLetters, "ABC", "Capital Letters"), (.lowerLetters, "abc", "Small Letters"),
        (.roman, "I II III", "Roman Numerals"),
    ]
    static let spotlightForms: [(form: SpotlightForm, title: String, role: Icon.Role)] = [
        (.roundedRect, "Rounded Rectangle", .formRoundedRect), (.rect, "Rectangle", .formRect), (.ellipse, "Ellipse", .formEllipse),
    ]

    private func changed(_ change: StyleChange) { delegate?.topBarChanged(change) }

    private func wireOptions() {
        colorPill.onPress = { [weak self] in
            guard let self else { return }
            ScreenPresence.show(ColorPopover.make(self.makeColorPalette()), below: self.colorPill)
        }
        strokePill.makeMenu = { [weak self] in
            self?.menu(strokeWidths().map { width in
                (Self.points(width), Icon.strokeSample(width: CGFloat(width), Self.points(width), for: .menu),
                 self?.state?.style.strokeWidth == width, StyleChange.strokeWidth(width))
            }) ?? NSMenu()
        }
        fontSizePill.makeMenu = { [weak self] in
            self?.menu(fontSizes().map { size in
                (Self.points(size), nil, self?.state?.style.fontSize == size, StyleChange.fontSize(size))
            }) ?? NSMenu()
        }
        textStylePill.makeMenu = { [weak self] in
            self?.menu(Self.textStyles.map { entry in
                (entry.title, Icon.image(entry.role, entry.title, for: .menu), self?.state?.style.textStyle == entry.style,
                 StyleChange.textStyle(entry.style))
            }) ?? NSMenu()
        }
        arrowStylePill.makeMenu = { [weak self] in
            self?.menu(Self.arrowStyles.map { entry in
                (entry.title, Icon.image(entry.role, entry.title, for: .menu), self?.state?.style.arrowStyle == entry.style,
                 StyleChange.arrowStyle(entry.style))
            }) ?? NSMenu()
        }
        counterStylePill.makeMenu = { [weak self] in
            guard let self else { return NSMenu() }
            let menu = self.menu(Self.counterStyles.map { entry in
                (entry.title, nil, self.state?.style.counterStyle == entry.style, StyleChange.counterStyle(entry.style))
            })
            for (item, entry) in zip(menu.items, Self.counterStyles) { item.setAccessibilityLabel(entry.name) }
            menu.addItem(.separator())
            menu.addItem(ActionMenuItem(title: "Restart Numbering") { [weak self] in self?.changed(.restartNumbering) })
            return menu
        }
        redactionStylePill.makeMenu = { [weak self] in
            self?.menu(EditorTools.redactionStyles.map { entry in
                (entry.name, nil, self?.state?.redaction == entry.style, StyleChange.redactionStyle(entry.style))
            }) ?? NSMenu()
        }
        spotlightFormPill.makeMenu = { [weak self] in
            self?.menu(Self.spotlightForms.map { entry in
                (entry.title, Icon.image(entry.role, entry.title, for: .menu), self?.state?.spotlightForm == entry.form,
                 StyleChange.spotlightForm(entry.form))
            }) ?? NSMenu()
        }
        fillPill.onPress = { [weak self] in
            guard let self, let state = self.state else { return }
            self.changed(.fill(!state.style.filled))
        }
        redactionStrengthPill.onChange = { [weak self] value in self?.changed(.redactionStrength(value)) }
        spotlightStrengthPill.onChange = { [weak self] value in self?.changed(.spotlightStrength(value)) }
    }

    private func menu(_ entries: [(String, NSImage?, Bool, StyleChange)]) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        for (title, image, checked, change) in entries {
            menu.addItem(ActionMenuItem(title: title, image: image, checked: checked) { [weak self] in self?.changed(change) })
        }
        return menu
    }

    /// The palette the colour pill opens, for the current colour.
    func makeColorPalette() -> ColorPaletteView {
        let palette = ColorPaletteView(current: state?.style.color ?? EditorPalette.presets[0].ffi,
                                       showsNames: state?.colorNames ?? false)
        palette.onChoose = { [weak self] color in self?.changed(.color(color)) }
        palette.onOther = { [weak self] in self?.showColorPanel() }
        return palette
    }

    private func showColorPanel() {
        let panel = NSColorPanel.shared
        panel.setTarget(self)
        panel.setAction(#selector(colorPanelChanged(_:)))
        if let color = state?.style.color { panel.color = EditorPalette.color(color) }
        ScreenPresence.showColorPanel()
    }

    @objc private func colorPanelChanged(_ sender: NSColorPanel) {
        changed(.color(EditorPalette.ffi(sender.color)))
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

    /// 12 points right of the zoom button; 12 from the edge when the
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
        let height = ChromeDrawing.pillHeight
        let y = ((bounds.height - height) / 2).rounded()
        var x = leadingInset

        let panels = visiblePanels
        let cropping = isCropping
        // Where the window is too narrow for the strip at its smallest
        // beside the panel buttons, they close up: 4 apart, 8 before it.
        let count = CGFloat(panels.count)
        let smallestRow = (ToolStripView.compactSegmentWidth - 4) * CGFloat(strip.segments.count) + 12
            + ChromeDrawing.glyphButtonWidth + 8 + doneButton.naturalWidth
        let spread = count * ChromeDrawing.glyphButtonWidth + max(0, count - 1) * 8 + 16
        let tight = !cropping && panels.count > 1 && bounds.width - Self.edgeInset - (x + spread) < smallestRow
        let (between, after): (CGFloat, CGFloat) = tight ? (4, 8) : (8, 16)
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
        let right = bounds.width - Self.edgeInset
        let doneWidth = doneButton.naturalWidth
        let wordsWidth = saveAsButton.body.padding * 2 + ChromeDrawing.width(of: [.text("Save As…")])
        func fixedWidth(segment: CGFloat, icon: Bool) -> CGFloat {
            segment * CGFloat(strip.segments.count) + 12 + (icon ? ChromeDrawing.glyphButtonWidth : wordsWidth) + 8 + doneWidth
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
        strip.frame = NSRect(x: x, y: y, width: strip.naturalWidth, height: height)
        x = strip.frame.maxX + 12

        let doneFrame = NSRect(x: right - doneWidth, y: y, width: doneWidth, height: height)
        let saveAsWidth = saveAsButton.naturalWidth
        let saveAsFrame = NSRect(x: doneFrame.minX - 8 - saveAsWidth, y: y, width: saveAsWidth, height: height)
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
                x += width + 8
            }
        }
    }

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
        let height = ChromeDrawing.pillHeight
        let right = bounds.width - Self.edgeInset
        let cropWidth = cropButton.naturalWidth
        cropButton.frame = NSRect(x: right - cropWidth, y: y, width: cropWidth, height: height)
        let cancelWidth = cancelButton.naturalWidth
        cancelButton.frame = NSRect(x: cropButton.frame.minX - 8 - cancelWidth, y: y, width: cancelWidth, height: height)
        let limit = cancelButton.frame.minX - 12

        // Groups left to right; a divider stands before the turn and size
        // sections when something shows on both sides of it.
        let groups: [[(Pill, CGFloat)]] = [
            [(aspectPill, 8)], [(widthField, 6), (swapButton, 6), (heightField, 8)], [(canvasFillPill, 8)],
            [(rotateButton, 6), (flipButton, 8)], [(imageSizeLabel, 6)], [(imageSizePill, 8)],
        ]
        let section = [0, 0, 0, 1, 2, 2]
        // Dropped first to last.
        let dropOrder = [4, 1, 5, 2, 3, 0]
        func width(of group: [(Pill, CGFloat)]) -> CGFloat { group.reduce(0) { $0 + $1.0.naturalWidth + $1.1 } }
        func needed(_ shown: Set<Int>) -> CGFloat {
            var total: CGFloat = 0
            var previousSection: Int?
            for i in groups.indices where shown.contains(i) {
                if let previousSection, previousSection != section[i] { total += BarDivider.width - 8 }
                previousSection = section[i]
                total += width(of: groups[i])
            }
            return total - 8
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
                x -= 8
                divider.isHidden = false
                divider.frame = NSRect(x: x, y: y, width: BarDivider.width, height: height)
                x += BarDivider.width
            }
            if visible { previousSection = section[i] }
            for (pill, gap) in group {
                pill.isHidden = !visible
                guard visible else { continue }
                pill.frame = NSRect(x: x, y: y, width: pill.naturalWidth, height: height)
                x += pill.naturalWidth + gap
            }
        }
    }

    private func updateSaveAsFace() {
        let parts: [PillPart] = savesAsIcon ? (Icon.image(.save, "Save As…").map { [.image($0)] } ?? []) : [.text("Save As…")]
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
