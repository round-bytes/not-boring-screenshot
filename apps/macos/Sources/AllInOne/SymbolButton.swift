import AppKit

/// A button of a panel over the screen: a symbol above its name, an accent
/// fill when lit. All are as wide as each other, but for a long name.
@MainActor
class SymbolButton: ChromeButton {
    var onPress: (() -> Void)?
    var role: Icon.Role { didSet { lookChanged(role != oldValue) } }
    var isLit = false {
        didSet {
            lookChanged(isLit != oldValue)
            setAccessibilityValue(isLit ? "selected" : "")
        }
    }

    /// `key` is what presses it from the keyboard, for its tooltip.
    init(title: String, role: Icon.Role, key: String?) {
        self.role = role
        super.init(frame: .zero)
        worksWhileInactive = true
        self.title = title
        isBordered = false
        setButtonType(.momentaryPushIn)
        target = self
        action = #selector(pressed)
        setAccessibilityLabel(title)
        showKey(key)
        let name = NSAttributedString(string: title, attributes: [.font: Typography.modeLabel]).size().width.rounded(.up)
        let least = ChromeDrawing.modeButtonSize
        setFrameSize(CGSize(width: max(least.width, name + 2 * ChromeDrawing.modeNameInset), height: least.height))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func showKey(_ key: String?) { toolTip = key.map { "\(title) (\($0))" } ?? title }

    @objc private func pressed() { onPress?() }

    override var isFlipped: Bool { false }

    /// The symbol's own colour; nil draws it like the name.
    var symbolTint: NSColor? { nil }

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
        let text = NSAttributedString(string: title, attributes: [.font: Typography.modeLabel, .foregroundColor: ink])
        let size = text.size()
        let font = Typography.modeLabel
        // The names share a line whatever the symbols' heights.
        let baseline: CGFloat = 10
        text.draw(at: CGPoint(x: ((bounds.width - size.width) / 2).rounded(), y: baseline + font.descender))
        guard let image = Icon.image(role, title, for: .mode) else { return }
        let top = baseline + font.capHeight, middle = top + (bounds.height - top) / 2
        ChromeDrawing.draw(image, in: CGRect(x: ((bounds.width - image.size.width) / 2).rounded(),
                                             y: (middle - image.size.height / 2).rounded(),
                                             width: image.size.width, height: image.size.height), tint: isLit ? ink : symbolTint ?? ink)
    }
}

/// A button that is on or off: its symbol has the accent colour when it is
/// on, and is struck through when it is off.
@MainActor
final class SymbolToggle: SymbolButton {
    private let on: Icon.Role, off: Icon.Role
    var isOn = false {
        didSet {
            role = isOn ? on : off
            setAccessibilityValue(isOn ? 1 : 0)
        }
    }

    init(title: String, on: Icon.Role, off: Icon.Role) {
        (self.on, self.off) = (on, off)
        super.init(title: title, role: off, key: nil)
        setAccessibilityRole(.checkBox)
        setAccessibilityValue(0)
    }

    override var symbolTint: NSColor? { isOn ? .controlAccentColor : nil }
}

/// Buttons side by side, a thin line between two groups; as large as it
/// needs to be. A menu's arrow belongs to the button before it.
@MainActor
final class SymbolRow: NSView {
    init(_ groups: [[NSView]]) {
        super.init(frame: .zero)
        let inset = ChromeDrawing.capturePanelInset
        var x = inset
        for (index, group) in groups.enumerated() {
            if index > 0 {
                let divider = BarDivider()
                divider.frame = CGRect(x: x, y: inset, width: BarDivider.width, height: ChromeDrawing.modeButtonSize.height)
                addSubview(divider)
                x += BarDivider.width
            }
            for view in group {
                view.setFrameOrigin(CGPoint(x: x, y: ((ChromeDrawing.capturePanelHeight - view.frame.height) / 2).rounded()))
                addSubview(view)
                x += view.frame.width
                if view is MenuPill && view !== group.last { x += ChromeDrawing.capturePanelSpacing }
            }
        }
        frame.size = CGSize(width: x + inset, height: ChromeDrawing.capturePanelHeight)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
}
