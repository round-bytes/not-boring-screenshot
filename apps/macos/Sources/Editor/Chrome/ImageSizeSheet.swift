import AppKit

/// "Custom…" in the Image size menu: a small sheet asking for the exported
/// image's width and height in pixels. The ratio stays the frame's, so
/// typing one side sets the other; the size lies between 5% and 100% of the
/// frame.
@MainActor
final class ImageSizeSheet: NSObject, NSTextFieldDelegate {
    /// The frame's size at 100%.
    let fullWidth: UInt32
    let fullHeight: UInt32
    let window: NSPanel
    let widthField = NSTextField()
    let heightField = NSTextField()
    let setButton = NSButton(title: String(localized: .editorSetSize), target: nil, action: nil)
    let cancelButton = NSButton(title: String(localized: .commonCancel), target: nil, action: nil)
    let note = NSTextField(labelWithString: "")
    /// The scale chosen, 0.05...1.
    var onSet: ((Float) -> Void)?
    /// The sheet closed, by either button.
    var onEnd: (() -> Void)?
    /// The scale what is typed gives; nil while it is not a size allowed.
    private(set) var scale: Float?

    static let minimumScale: Float = 0.05
    /// The sheet's width and side margins, in points.
    private static let width: CGFloat = 320
    private static let margin: CGFloat = 24

    init(fullWidth: UInt32, fullHeight: UInt32, scale: Float) {
        self.fullWidth = max(fullWidth, 1)
        self.fullHeight = max(fullHeight, 1)
        window = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 320, height: 160), styleMask: [.titled, .docModalWindow],
                         backing: .buffered, defer: true)
        super.init()
        window.isReleasedWhenClosed = false
        window.title = String(localized: .editorImageSize)
        buildContent()
        let start = min(max(scale.isFinite ? scale : 1, Self.minimumScale), 1)
        widthField.stringValue = String(Self.side(self.fullWidth, start))
        heightField.stringValue = String(Self.side(self.fullHeight, start))
        self.scale = start
        setButton.isEnabled = true
    }

    /// `full` at `scale`, as the core rounds the final size: at least 1.
    static func side(_ full: UInt32, _ scale: Float) -> UInt32 {
        max(UInt32((Float(full) * scale).rounded()), 1)
    }

    /// The scale `text` typed as a side of `full` pixels gives, or nil: not
    /// a whole number above zero, larger than `full`, or under 5% of it.
    static func scale(for text: String, of full: UInt32) -> Float? {
        guard full > 0, let value = EditorTopBar.parseCropValue(text), value <= full else { return nil }
        // At least 5%: twenty times the side reaches the full side.
        guard UInt64(value) * 20 >= UInt64(full) else { return nil }
        return max(Float(Double(value) / Double(full)), minimumScale)
    }

    /// Types `text` into the width or height field, as the keyboard would.
    func type(_ text: String, in field: CropField) {
        (field == .width ? widthField : heightField).stringValue = text
        changed(field)
    }

    private func changed(_ field: CropField) {
        let text = (field == .width ? widthField : heightField).stringValue
        scale = Self.scale(for: text, of: field == .width ? fullWidth : fullHeight)
        if let scale {
            // The ratio stays: the other side follows.
            if field == .width {
                heightField.stringValue = String(Self.side(fullHeight, scale))
            } else {
                widthField.stringValue = String(Self.side(fullWidth, scale))
            }
        }
        setButton.isEnabled = scale != nil
    }

    func controlTextDidChange(_ notification: Notification) {
        changed((notification.object as? NSTextField) === heightField ? .height : .width)
    }

    @objc func confirm() {
        guard let scale else { return }
        onSet?(scale)
        end()
    }

    @objc func cancel() { end() }

    private func end() {
        window.sheetParent?.endSheet(window)
        window.orderOut(nil)
        onEnd?()
    }

    private func buildContent() {
        func label(_ text: String) -> NSTextField {
            let field = NSTextField(labelWithString: text)
            field.alignment = .right
            return field
        }
        for (field, name) in [(widthField, String(localized: .editorWidth)), (heightField, String(localized: .editorHeight))] {
            field.delegate = self
            field.alignment = .right
            field.setAccessibilityLabel(name)
            field.widthAnchor.constraint(equalToConstant: 80).isActive = true
        }
        widthField.nextKeyView = heightField
        heightField.nextKeyView = widthField
        let grid = NSGridView(views: [
            [label(String(localized: .editorWidthLabel)), widthField, NSTextField(labelWithString: "px")],
            [label(String(localized: .editorHeightLabel)), heightField, NSTextField(labelWithString: "px")],
        ])
        grid.rowSpacing = 8
        grid.columnSpacing = 8
        grid.column(at: 0).xPlacement = .trailing
        grid.setContentHuggingPriority(.required, for: .horizontal)
        note.stringValue = String(localized: .editorSizeNote(width: String(fullWidth), height: String(fullHeight)))
        note.font = Typography.toolbarSecondary
        note.textColor = .secondaryLabelColor
        note.lineBreakMode = .byWordWrapping
        note.preferredMaxLayoutWidth = Self.width - 2 * Self.margin
        setButton.target = self
        setButton.action = #selector(confirm)
        setButton.keyEquivalent = "\r"
        cancelButton.target = self
        cancelButton.action = #selector(cancel)
        cancelButton.keyEquivalent = "\u{1b}"
        let content = NSView()
        for view in [grid, note, cancelButton, setButton] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
        }
        for button in [cancelButton, setButton] {
            button.setContentHuggingPriority(.required, for: .horizontal)
            button.widthAnchor.constraint(greaterThanOrEqualToConstant: 80).isActive = true
        }
        // A fixed width; the buttons at the bottom trailing corner.
        let margin = Self.margin
        NSLayoutConstraint.activate([
            content.widthAnchor.constraint(equalToConstant: Self.width),
            grid.topAnchor.constraint(equalTo: content.topAnchor, constant: 20),
            grid.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: margin),
            note.topAnchor.constraint(equalTo: grid.bottomAnchor, constant: 14),
            note.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: margin),
            note.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -margin),
            setButton.topAnchor.constraint(equalTo: note.bottomAnchor, constant: 18),
            setButton.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -margin),
            setButton.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -20),
            cancelButton.firstBaselineAnchor.constraint(equalTo: setButton.firstBaselineAnchor),
            cancelButton.trailingAnchor.constraint(equalTo: setButton.leadingAnchor, constant: -8),
        ])
        window.contentView = content
        window.setContentSize(content.fittingSize)
    }
}
