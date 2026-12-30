import AppKit

/// A key that was pressed, with what was held down.
struct KeyPress: Equatable {
    let keyCode: UInt16
    /// What the key types on its own, without the modifiers.
    let characters: String?
    let modifiers: NSEvent.ModifierFlags
}

enum KeystrokeFormatter {
    /// "⌘⇧4", "↩", "F5", with ⌘ first; nil for what is not to be shown.
    static func text(_ press: KeyPress, onlyShortcuts: Bool) -> String? {
        if onlyShortcuts && !isShortcut(press) { return nil }
        let command = press.modifiers.contains(.command) ? "⌘" : ""
        return name(of: press).map { command + press.modifiers.subtracting(.command).symbols + $0 }
    }

    /// Option alone types letters of its own ("@" is ⌥L on a German
    /// keyboard), so with it only the keys that type nothing count.
    private static func isShortcut(_ press: KeyPress) -> Bool {
        if !press.modifiers.isDisjoint(with: [.command, .control]) { return true }
        return press.modifiers.contains(.option) && press.keyCode != space && names[press.keyCode] != nil
    }

    private static func name(of press: KeyPress) -> String? {
        if let name = names[press.keyCode] { return name }
        guard let characters = press.characters, !characters.isEmpty,
              characters.unicodeScalars.allSatisfy({ ![.control, .privateUse, .unassigned].contains($0.properties.generalCategory) }) else { return nil }
        return characters.uppercased()
    }

    private static let space: UInt16 = 49
    /// The keys that type nothing readable.
    private static let names: [UInt16: String] = [
        36: "↩", 76: "↩", 48: "⇥", space: String(localized: .keySpace), 51: "⌫", 117: "⌦", 53: "⎋", 115: "↖", 119: "↘", 116: "⇞", 121: "⇟",
        123: "←", 124: "→", 125: "↓", 126: "↑",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12",
        105: "F13", 107: "F14", 113: "F15", 106: "F16", 64: "F17", 79: "F18", 80: "F19", 90: "F20",
    ]
}

/// The keys just pressed, on a piece of glass in the recorded area. Nothing
/// is kept but what it shows.
@MainActor
final class KeystrokesPanel: CapturePanel, MadeForRecordings {
    static let seconds: TimeInterval = 1.5
    /// What it shows; nil while it shows nothing.
    private(set) var text: String?
    private var area: CGRect
    private let style: KeystrokeStyle
    private let after: Later.Runner
    private let view = KeystrokesView()
    /// Counts the presses: only the last one's time counts.
    private var count = 0

    init(area: CGRect, style: KeystrokeStyle, after: @escaping Later.Runner = Later.onMain) {
        self.area = area
        self.style = style
        self.after = after
        view.drawsPlate = !style.blursBackground
        super.init(content: view, glass: style.blursBackground)
        ignoresMouseEvents = true
        level = Self.recordingLevel
        appearance = NSAppearance(named: style.theme.appearanceName)
        view.scale = style.size.scale
        alphaValue = 0
        move(to: area)
    }

    /// `stays` keeps it on until the panel goes, for the options' preview.
    func pressed(_ press: KeyPress, stays: Bool = false) {
        guard let text = KeystrokeFormatter.text(press, onlyShortcuts: style.onlyShortcuts) else { return }
        self.text = text
        view.text = text
        move(to: area)
        Motion.animate { animator().alphaValue = 1 }
        count += 1
        guard !stays else { return }
        after(Self.seconds) { [weak self, count] in
            guard let self, self.count == count else { return }
            self.text = nil
            Motion.animate { self.animator().alphaValue = 0 }
        }
    }

    func move(to area: CGRect) {
        self.area = area
        place(Self.frame(size: view.size, area: area, position: style.position))
    }

    static func frame(size: CGSize, area: CGRect, position: KeystrokePosition) -> CGRect {
        let inset = ChromeDrawing.keystrokesMargin(in: area)
        let x = switch position {
        case .bottomLeft, .topLeft: area.minX + inset
        case .bottomCenter, .topCenter: (area.midX - size.width / 2).rounded()
        case .bottomRight, .topRight: area.maxX - inset - size.width
        }
        return CGRect(origin: CGPoint(x: x, y: position.isAtTop ? area.maxY - inset - size.height : area.minY + inset), size: size)
    }

    /// Shows on `screen` what a recording of it would, until it is taken
    /// away, for the options.
    static func preview(_ style: KeystrokeStyle, on screen: CGRect) -> KeystrokesPanel {
        let panel = KeystrokesPanel(area: screen, style: style)
        ScreenPresence.orderFront(panel)
        panel.pressed(KeyPress(keyCode: 3, characters: "f", modifiers: [.command, .shift]), stays: true)
        return panel
    }
}

@MainActor
private final class KeystrokesView: NSView {
    var text = "" { didSet { if text != oldValue { needsDisplay = true } } }
    var scale: CGFloat = 1
    /// No glass is behind it: it draws what the keys stand on.
    var drawsPlate = false

    private var font: NSFont {
        let usual = Typography.keystrokes
        return NSFont(descriptor: usual.fontDescriptor, size: usual.pointSize * scale) ?? usual
    }

    private var drawn: NSAttributedString {
        NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: NSColor.labelColor])
    }

    /// As wide as the text needs, and never narrower than a key.
    var size: CGSize {
        let inset = ChromeDrawing.keystrokesInset, text = drawn.size()
        let height = text.height.rounded(.up) + 2 * (inset.height * scale).rounded()
        return CGSize(width: max(text.width.rounded(.up) + 2 * (inset.width * scale).rounded(), height), height: height)
    }

    override func draw(_ dirtyRect: NSRect) {
        if drawsPlate {
            let radius = min(CornerRadius.floating, bounds.height / 2)
            Glass.panelFill.withAlphaComponent(1).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).fill()
        }
        let text = drawn, font = font
        text.draw(at: CGPoint(x: bounds.midX - text.size().width / 2, y: bounds.midY - font.capHeight / 2 + font.descender))
    }
}
