import AppKit

/// System materials for floating UI: Liquid Glass on macOS 26 and later
/// (`NSGlassEffectView`, the `.glass` bezel style), the HUD visual-effect
/// material before that. Using the system's materials means light and dark
/// appearance, Reduce Transparency and Increase Contrast are handled by AppKit.
@MainActor
enum Glass {
    /// A rounded material container with `content` filling it.
    static func container(cornerRadius: CGFloat, content: NSView) -> NSView {
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView()
            glass.style = .regular
            glass.cornerRadius = cornerRadius
            glass.contentView = content
            return glass
        }
        let effect = NSVisualEffectView()
        effect.material = .hudWindow
        effect.blendingMode = .withinWindow
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = cornerRadius
        effect.layer?.masksToBounds = true
        content.frame = effect.bounds
        content.autoresizingMask = [.width, .height]
        effect.addSubview(content)
        return effect
    }

    /// False draws every plate and bar background in plain colours instead
    /// of the system's live materials. The macOS 14 and 15 look; renders
    /// made off screen use it too, since a live material cannot be drawn
    /// into a bitmap.
    static var usesSystemMaterials = true

    /// A plate of glass with rounded corners under `content`, for the
    /// editor's pills and button groups: Liquid Glass on macOS 26, a drawn
    /// translucent plate before it.
    static func plate(cornerRadius: CGFloat, content: NSView) -> NSView {
        if usesSystemMaterials, #available(macOS 26.0, *) {
            let glass = PassThroughGlassView()
            glass.style = .regular
            glass.cornerRadius = cornerRadius
            glass.contentView = content
            return glass
        }
        let plate = DrawnPlate(cornerRadius: cornerRadius)
        plate.addSubview(content)
        return plate
    }

    /// The whole background of a small borderless panel, `content` filling
    /// it: Liquid Glass on macOS 26, the HUD material before it, and a drawn
    /// plate that hides what is behind it when materials are off.
    static func panel(cornerRadius: CGFloat, content: NSView) -> NSView {
        guard usesSystemMaterials else {
            let plate = DrawnPlate(cornerRadius: cornerRadius, fill: panelFill)
            plate.frame = content.frame
            plate.addSubview(content)
            return plate
        }
        let container = container(cornerRadius: cornerRadius, content: content)
        // Nothing of ours is behind the panel, only the other windows.
        (container as? NSVisualEffectView)?.blendingMode = .behindWindow
        return container
    }

    /// The background of a bar along the window's edge: the title bar's own
    /// material, or the window colour when materials are off.
    static func barBackground() -> NSView {
        if usesSystemMaterials {
            let effect = PassThroughEffectView()
            effect.material = .titlebar
            effect.blendingMode = .behindWindow
            effect.state = .followsWindowActiveState
            return effect
        }
        return DrawnBarBackground()
    }

    /// The drawn plate's fill and edge.
    static let plateFill = NSColor(name: "nbs.plateFill") { appearance in
        appearance.isDark ? NSColor(white: 1, alpha: 0.11) : NSColor(white: 1, alpha: 0.88)
    }
    static let plateEdge = NSColor(name: "nbs.plateEdge") { appearance in
        appearance.isDark ? NSColor(white: 1, alpha: 0.12) : NSColor(white: 0, alpha: 0.13)
    }

    static let panelFill = NSColor(name: "nbs.panelFill") { appearance in
        appearance.isDark ? NSColor(white: 0.16, alpha: 0.94) : NSColor(white: 0.97, alpha: 0.94)
    }

    enum Shape {
        case circle, capsule
    }

    /// Styles a button as a glass control on macOS 26; before that a
    /// standard bezel that reads on a dark backdrop.
    static func style(_ button: NSButton, shape: Shape) {
        button.controlSize = .small
        if #available(macOS 26.0, *) {
            button.bezelStyle = .glass
            button.borderShape = shape == .circle ? .circle : .capsule
            button.isBordered = true
        } else {
            button.bezelStyle = shape == .circle ? .circular : .rounded
            button.isBordered = true
        }
    }
}

extension NSAppearance {
    var isDark: Bool { bestMatch(from: [.aqua, .darkAqua]) == .darkAqua }
}

/// Glass that takes no clicks itself: they go to its content or through.
@available(macOS 26.0, *)
private final class PassThroughGlassView: NSGlassEffectView {
    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return hit === self ? nil : hit
    }
}

/// A material that takes no clicks: the bar behind it gets them.
private final class PassThroughEffectView: NSVisualEffectView {
    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return hit === self ? nil : hit
    }
}

/// The plate drawn where Liquid Glass is not used: a translucent rounded
/// rectangle with a hairline edge. Its content fills it.
private final class DrawnPlate: NSView {
    private let cornerRadius: CGFloat
    private let fill: NSColor

    init(cornerRadius: CGFloat, fill: NSColor = Glass.plateFill) {
        self.cornerRadius = cornerRadius
        self.fill = fill
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layout() {
        super.layout()
        subviews.forEach { $0.frame = bounds }
    }

    override func draw(_ dirtyRect: NSRect) {
        let radius = min(cornerRadius, bounds.height / 2, bounds.width / 2)
        let inset = 0.5 / max(window?.backingScaleFactor ?? 2, 1)
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: inset, dy: inset), xRadius: radius, yRadius: radius)
        fill.setFill()
        path.fill()
        Glass.plateEdge.setStroke()
        path.lineWidth = inset * 2
        path.stroke()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return hit === self ? nil : hit
    }
}

/// The bar background drawn where the title bar material is not used.
private final class DrawnBarBackground: NSView {
    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        bounds.fill()
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
