import AppKit

/// The grid of captures: it turns Return, Delete, a double click and a right
/// click into requests.
@MainActor
final class HistoryGrid: NSCollectionView {
    var onRestore: (() -> Void)?
    var onDelete: (() -> Void)?
    /// The menu for the capture at an index.
    var menuForItem: ((Int) -> NSMenu)?

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 36, 76: onRestore?()                                // Return, Enter
        case 51, 117: onDelete?()                                // Delete, Forward Delete
        default: super.keyDown(with: event)
        }
    }

    override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)
        if event.clickCount == 2, indexPathForItem(at: convert(event.locationInWindow, from: nil)) != nil { onRestore?() }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let path = indexPathForItem(at: convert(event.locationInWindow, from: nil)) else { return nil }
        window?.makeFirstResponder(self)
        selectionIndexPaths = [path]
        return menuForItem?(path.item)
    }
}

/// One capture: its picture, whole unless it is very long, on a plate, and
/// when it was taken.
@MainActor
final class HistoryItem: NSCollectionViewItem {
    static let identifier = NSUserInterfaceItemIdentifier("capture")
    /// The entry shown now: a picture that arrives late is checked against it.
    private(set) var entryID: UUID?
    private let tile = HistoryTile(frame: .zero)

    override func loadView() { view = tile }

    override var isSelected: Bool { didSet { tile.isSelected = isSelected } }

    var picture: NSImage? {
        get { tile.picture }
        set { tile.picture = newValue }
    }

    func show(_ entry: HistoryEntry, picture: NSImage?) {
        entryID = entry.id
        tile.picture = picture
        tile.badge = MediaBadge(media: entry.media, duration: entry.duration)
        tile.caption = Self.time.string(from: entry.createdAt)
        let size = "\(Int(entry.pixelSize.width)) × \(Int(entry.pixelSize.height)) pixels"
        tile.toolTip = entry.name.map { "\($0)\n\(size)" } ?? size
        tile.setAccessibilityLabel("\(entry.name ?? "Capture"), \(tile.caption)")
    }

    /// "Today at 14:32", as the user's region writes it.
    private static let time: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        formatter.doesRelativeDateFormatting = true
        return formatter
    }()
}

@MainActor
final class HistoryTile: NSView {
    var picture: NSImage? { didSet { needsDisplay = true } }
    /// On a recording: over the plate's lower left corner.
    var badge: MediaBadge? { didSet { needsDisplay = true } }
    var caption = "" { didSet { needsDisplay = true } }
    var isSelected = false {
        didSet {
            guard isSelected != oldValue else { return }
            Motion.fadeNextDrawing(of: self)
            needsDisplay = true
            setAccessibilitySelected(isSelected)
        }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func draw(_ dirtyRect: NSRect) {
        let ring = ChromeDrawing.ringWidth + ChromeDrawing.ringGap
        let plate = CGRect(x: ring, y: ChromeDrawing.historyCaptionHeight + ring, width: bounds.width - 2 * ring,
                           height: bounds.height - ChromeDrawing.historyCaptionHeight - 2 * ring)
        let radius = CornerRadius.floating(for: plate.size)
        let shape = NSBezierPath(roundedRect: plate, xRadius: radius, yRadius: radius)
        NSColor.quaternarySystemFill.setFill()
        shape.fill()
        if let picture, picture.size.width > 0, picture.size.height > 0 {
            NSGraphicsContext.saveGraphicsState()
            shape.addClip()
            // Whole, and no larger than it is.
            let k = min(1, plate.width / picture.size.width, plate.height / picture.size.height)
            let size = CGSize(width: picture.size.width * k, height: picture.size.height * k)
            NSGraphicsContext.current?.imageInterpolation = .high
            picture.draw(in: CGRect(x: plate.midX - size.width / 2, y: plate.midY - size.height / 2, width: size.width, height: size.height))
            NSGraphicsContext.restoreGraphicsState()
        }
        NSColor.separatorColor.setStroke()
        shape.lineWidth = 1
        shape.stroke()
        badge?.draw(at: CGPoint(x: plate.minX + MediaBadge.inset, y: plate.minY + MediaBadge.inset))
        if isSelected {
            let inset = ChromeDrawing.ringWidth / 2
            let outline = NSBezierPath(roundedRect: plate.insetBy(dx: inset - ring, dy: inset - ring), xRadius: radius + ring - inset,
                                       yRadius: radius + ring - inset)
            outline.lineWidth = ChromeDrawing.ringWidth
            NSColor.controlAccentColor.setStroke()
            outline.stroke()
        }
        let text = NSAttributedString(string: caption, attributes: [
            .font: Typography.toolbarSecondary, .foregroundColor: isSelected ? NSColor.labelColor : .secondaryLabelColor,
        ])
        let size = text.size()
        text.draw(at: CGPoint(x: ((bounds.width - size.width) / 2).rounded(), y: ((ChromeDrawing.historyCaptionHeight - size.height) / 2).rounded()))
    }
}
