import AppKit

/// The record bar's lower panel: the two ways to record, one row each.
@MainActor
final class RecordListPanel: CapturePanel {
    let recordGIF = RecordRow(title: String(localized: .recordingRecordGif), role: .gifBadge)
    let record = RecordRow(title: String(localized: .recordingRecordVideo), role: .recordVideo)

    init() {
        let list = RecordList()
        list.frame.size = RecordBar.panelSize
        super.init(content: list)
        let row = ChromeDrawing.recordRowHeight, width = ChromeDrawing.recordBarWidth
        recordGIF.frame = CGRect(x: 0, y: row, width: width, height: row)
        recordGIF.corners = .top
        record.frame = CGRect(x: 0, y: 0, width: width, height: row)
        record.corners = .bottom
        [recordGIF, record].forEach(list.addSubview)
    }
}

/// Draws the hairline between the rows.
@MainActor
private final class RecordList: NSView {
    override func draw(_ dirtyRect: NSRect) {
        ChromeDrawing.horizontalHairline(y: ChromeDrawing.recordRowHeight, x: 0, width: ChromeDrawing.recordBarWidth,
                                         scale: window?.backingScaleFactor ?? 2)
    }
}

/// A row of the list, the whole of it a button: its glyph, its title, and
/// the shortcut that does the same at the right.
@MainActor
final class RecordRow: RecordCell {
    private let role: Icon.Role
    /// The shortcut shown; nil when there is none.
    private(set) var key: String?

    init(title: String, role: Icon.Role) {
        self.role = role
        super.init(name: title)
    }

    func showKey(_ key: String?) {
        self.key = key
        toolTip = key.map { "\(title) (\($0))" } ?? title
        setAccessibilityHelp(key)
        needsDisplay = true
    }

    /// The key as the row draws it: its modifiers set apart from it.
    var shownKey: String? {
        guard let key else { return nil }
        let modifiers = NSEvent.ModifierFlags([.control, .option, .shift, .command]).symbols
        guard let split = key.firstIndex(where: { !modifiers.contains($0) }), split != key.startIndex else { return key }
        return key[..<split] + ChromeDrawing.shortcutKeyGap + key[split...]
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if let image = Icon.image(role, title, for: ChromeDrawing.recordRowGlyph) {
            let frame = ChromeDrawing.frame(of: image.size, centredOn: CGPoint(x: ChromeDrawing.recordRowGlyphCenter, y: bounds.midY), scale: scale)
            ChromeDrawing.draw(image, in: frame, tint: .labelColor)
        }
        let name = NSAttributedString(string: title, attributes: [.font: Typography.toolbarEmphasized, .foregroundColor: NSColor.labelColor])
        ChromeDrawing.draw(name, font: Typography.toolbarEmphasized, x: ChromeDrawing.recordRowTitleX, centredIn: bounds, scale: scale)
        guard let key = shownKey else { return }
        let shortcut = NSAttributedString(string: key, attributes: [.font: Typography.toolbar, .foregroundColor: NSColor.secondaryLabelColor])
        let x = bounds.maxX - ChromeDrawing.recordRowKeyInset - shortcut.size().width.rounded(.up)
        ChromeDrawing.draw(shortcut, font: Typography.toolbar, x: x, centredIn: bounds, scale: scale)
    }
}
