import AppKit
import KeyboardShortcuts
import SwiftUI

/// What a shortcut recorder stands on: a bright plate under a shortcut, a dim
/// one while there is none. The two kinds of recorder are both search fields;
/// here they lose their own look and share this one.
final class RecorderPlate: NSView {
    static let size = CGSize(width: 154, height: 27)

    let field: NSSearchField
    private let isSet: () -> Bool
    private var observers: [NSObjectProtocol] = []
    private var hint: NSKeyValueObservation?
    /// The x that clears the shortcut shows while the pointer is here.
    private(set) var isHovered = false { didSet { if isHovered != oldValue { refresh() } } }

    init(field: NSSearchField, isSet: @escaping () -> Bool) {
        self.field = field
        self.isSet = isSet
        super.init(frame: CGRect(origin: .zero, size: Self.size))
        field.isBezeled = false
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = Typography.shortcutKeys
        addSubview(field)
        // A shortcut also changes from elsewhere, as by Restore Defaults.
        let center = NotificationCenter.default
        for (name, sender) in [(UserDefaults.didChangeNotification, nil), (NSControl.textDidEndEditingNotification, field)] {
            // Later: the recorder ends its own part first.
            observers.append(center.addObserver(forName: name, object: sender, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.refresh() }
            })
        }
        // The global recorder writes its own hint whenever it stops listening.
        hint = field.observe(\.placeholderString) { [weak self] _, _ in
            Task { @MainActor in
                guard let self, self.field.placeholderAttributedString?.string != String(localized: .shortcutRecorderRecord) else { return }
                self.refresh()
            }
        }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
        refresh()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
    }

    override var intrinsicContentSize: NSSize { Self.size }

    func refresh() {
        field.textColor = isSet() ? .white : .labelColor
        // The recorders write this one line in full strength; at rest it is a hint.
        if field.currentEditor() == nil {
            let centered = NSMutableParagraphStyle()
            centered.alignment = .center
            field.placeholderAttributedString = NSAttributedString(string: String(localized: .shortcutRecorderRecord), attributes: [
                .font: NSFont.systemFont(ofSize: NSFont.systemFontSize - 1), .foregroundColor: NSColor.tertiaryLabelColor, .paragraphStyle: centered,
            ])
        }
        // Transparent, not gone: the recorders put it there and take it away themselves.
        (field.cell as? NSSearchFieldCell)?.cancelButtonCell?.isTransparent = !isHovered
        field.needsDisplay = true
        needsDisplay = true
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false }

    override func layout() {
        super.layout()
        let height = field.intrinsicContentSize.height
        field.frame = CGRect(x: 4, y: ((bounds.height - height) / 2).rounded(), width: bounds.width - 8, height: height)
    }

    override func draw(_ dirtyRect: NSRect) {
        (isSet() ? NSColor.shortcutPlate : NSColor.labelColor.withAlphaComponent(0.08)).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill()
    }

    /// Anywhere on the plate begins listening.
    override func mouseDown(with event: NSEvent) {
        // Ours takes the keyboard from a press alone.
        if field is LocalShortcutRecorderField { field.mouseDown(with: event) } else { window?.makeFirstResponder(field) }
    }
}

private extension NSColor {
    /// Mid grey on either look, so that white keys read on it.
    static let shortcutPlate = NSColor(name: nil) { appearance in
        NSColor(white: appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? 0.44 : 0.5, alpha: 1)
    }
}

/// The recorder of a global shortcut on the shared plate.
struct GlobalShortcutRecorder: NSViewRepresentable {
    let name: KeyboardShortcuts.Name
    let title: String

    func makeNSView(context: Context) -> RecorderPlate {
        let field = KeyboardShortcuts.RecorderCocoa(for: name)
        field.setAccessibilityLabel(title)
        return RecorderPlate(field: field) { [name] in KeyboardShortcuts.getShortcut(for: name) != nil }
    }

    func updateNSView(_ plate: RecorderPlate, context: Context) { plate.refresh() }
}
