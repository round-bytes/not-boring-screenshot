import AppKit

/// The twelve tools in one capsule, hairlines between them; the
/// chosen tool is an accent capsule with a white glyph.
@MainActor
final class ToolStripView: NSView {
    static let segmentWidth: CGFloat = 36
    static let compactSegmentWidth: CGFloat = 28

    /// Called with the tool of a clicked segment.
    var onChoose: ((Tool) -> Void)?
    let segments: [ToolSegment]
    private let body: StripBody
    private let plate: NSView

    init(tools: [EditorTools.Info] = EditorTools.strip) {
        segments = tools.map { ToolSegment(info: $0) }
        body = StripBody(segments: segments)
        plate = Glass.plate(cornerRadius: ChromeDrawing.toolStripHeight / 2, content: body, fill: Glass.groupFill)
        super.init(frame: .zero)
        addSubview(plate)
        for segment in segments {
            segment.onPress = { [weak self] tool in self?.onChoose?(tool) }
        }
        setAccessibilityElement(true)
        setAccessibilityRole(.radioGroup)
        setAccessibilityLabel(String(localized: .editorTools))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Each segment's width: 36, narrower only when the window is.
    var segmentWidth: CGFloat = ToolStripView.segmentWidth {
        didSet {
            body.segmentWidth = segmentWidth
            needsLayout = true
        }
    }

    var naturalWidth: CGFloat { segmentWidth * CGFloat(segments.count) }

    /// The tool shown lit; nil (Crop) lights none.
    var chosen: Tool? {
        didSet {
            for segment in segments { segment.isLit = segment.tool == chosen }
            // The hairlines beside the lit segment come and go with it.
            if chosen != oldValue { Motion.fadeNextDrawing(of: body) }
            body.needsDisplay = true
        }
    }

    var tools: [Tool] { segments.map(\.tool) }
    var litTools: [Tool] { segments.filter(\.isLit).map(\.tool) }

    func segment(for tool: Tool) -> ToolSegment? { segments.first { $0.tool == tool } }

    override func layout() {
        super.layout()
        plate.frame = bounds
        body.frame = NSRect(origin: .zero, size: bounds.size)
    }
}

/// The strip's inside: lays out the segments and draws the dividers.
@MainActor
private final class StripBody: NSView {
    let segments: [ToolSegment]
    var segmentWidth = ToolStripView.segmentWidth {
        didSet { needsLayout = true }
    }

    init(segments: [ToolSegment]) {
        self.segments = segments
        super.init(frame: .zero)
        segments.forEach(addSubview)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layout() {
        super.layout()
        for (i, segment) in segments.enumerated() {
            segment.frame = NSRect(x: CGFloat(i) * segmentWidth, y: 0, width: segmentWidth, height: bounds.height)
        }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let scale = window?.backingScaleFactor ?? 2
        let hairline = 1 / scale
        NSColor.separatorColor.setFill()
        let length: CGFloat = 14
        for i in 1..<max(segments.count, 1) where !segments[i - 1].isLit && !segments[i].isLit {
            let x = ((CGFloat(i) * segmentWidth) * scale).rounded() / scale - hairline / 2
            NSRect(x: x, y: ((bounds.height - length) / 2).rounded(), width: hairline, height: length).fill()
        }
    }
}

/// One tool of the strip.
@MainActor
final class ToolSegment: ChromeButton {
    let tool: Tool
    let name: String
    private let glyph: NSImage?
    var onPress: ((Tool) -> Void)?

    var isLit = false {
        didSet {
            lookChanged(isLit != oldValue)
            needsDisplay = true
            setAccessibilityValue(isLit ? 1 : 0)
        }
    }

    init(info: EditorTools.Info) {
        tool = info.tool
        name = info.name
        let isShape = [Icon.Role.rectangle, .filledRectangle, .ellipse].contains(info.role)
        glyph = Icon.image(info.role, info.name, for: isShape ? .shapeTool : .toolbar)
        super.init(frame: .zero)
        title = ""
        isBordered = false
        setButtonType(.momentaryPushIn)
        target = self
        action = #selector(pressed)
        toolTip = info.name
        setAccessibilityLabel(info.name)
        setAccessibilityRole(.radioButton)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    @objc private func pressed() { onPress?(tool) }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let capsule = bounds.insetBy(dx: 0.5, dy: 0)
        let shape = NSBezierPath(roundedRect: capsule, xRadius: capsule.height / 2, yRadius: capsule.height / 2)
        if isLit {
            NSColor.controlAccentColor.setFill()
            shape.fill()
        } else {
            drawPointerFill(shape)
        }
        guard let glyph else { return }
        let scale = window?.backingScaleFactor ?? 2
        let origin = NSPoint(x: ((bounds.width - glyph.size.width) / 2 * scale).rounded() / scale,
                             y: ((bounds.height - glyph.size.height) / 2 * scale).rounded() / scale)
        ChromeDrawing.draw(glyph, in: NSRect(origin: origin, size: glyph.size), tint: isLit ? .white : .labelColor)
    }
}
