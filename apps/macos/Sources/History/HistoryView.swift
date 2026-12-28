import AppKit

/// The row of captures: it turns Return, Delete, a double click and a right
/// click into requests.
@MainActor
final class HistoryGrid: NSCollectionView {
    var onRestore: (() -> Void)?
    var onDelete: (() -> Void)?
    /// ⌘C: handled here, as the app is not the active one while the strip
    /// is up.
    var onCopy: (() -> Void)?
    /// A double click.
    var onOpen: (() -> Void)?
    /// The menu for the capture at an index.
    var menuForItem: ((Int) -> NSMenu)?

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard window?.firstResponder === self, event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
              event.charactersIgnoringModifiers?.lowercased() == "c", let onCopy else { return super.performKeyEquivalent(with: event) }
        onCopy()
        return true
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 36, 76: onRestore?()                                // Return, Enter
        case 51, 117: onDelete?()                                // Delete, Forward Delete
        default: super.keyDown(with: event)
        }
    }

    override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)
        if event.clickCount == 2, indexPathForItem(at: convert(event.locationInWindow, from: nil)) != nil { onOpen?() }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let path = indexPathForItem(at: convert(event.locationInWindow, from: nil)) else { return nil }
        window?.makeFirstResponder(self)
        selectionIndexPaths = [path]
        return menuForItem?(path.item)
    }
}

/// Scrolls the row sideways for a mouse wheel too, which only turns one way.
final class HistoryScrollView: NSScrollView {
    override func scrollWheel(with event: NSEvent) {
        guard !event.hasPreciseScrollingDeltas, abs(event.scrollingDeltaY) > abs(event.scrollingDeltaX),
              let row = documentView else { return super.scrollWheel(with: event) }
        let most = max(0, row.frame.width - contentView.bounds.width)
        let x = min(max(0, contentView.bounds.minX - event.scrollingDeltaY * ChromeDrawing.historyAppIconSide), most)
        contentView.scroll(to: CGPoint(x: x, y: contentView.bounds.minY))
        reflectScrolledClipView(contentView)
    }
}

/// One capture: its picture, whole unless it is very long, on a plate, the
/// icon of the app it was taken in, and its age. The chosen one offers
/// Restore in the age's place.
@MainActor
final class HistoryItem: NSCollectionViewItem {
    static let identifier = NSUserInterfaceItemIdentifier("capture")
    /// The entry shown now: a picture that arrives late is checked against it.
    private(set) var entryID: UUID?
    let tile = HistoryTile(frame: .zero)

    override func loadView() { view = tile }

    override var isSelected: Bool { didSet { tile.isSelected = isSelected } }

    var picture: NSImage? {
        get { tile.picture }
        set { tile.picture = newValue }
    }

    func show(_ entry: HistoryEntry, picture: NSImage?, appIcon: NSImage?, now: Date = Date(), restore: @escaping () -> Void) {
        entryID = entry.id
        tile.picture = picture
        tile.appIcon = appIcon
        tile.onRestore = restore
        tile.badge = MediaBadge(media: entry.media, duration: entry.duration)
        tile.caption = Self.age.localizedString(for: min(entry.createdAt, now), relativeTo: now)
        let size = String(localized: .historyPixelSize(width: String(Int(entry.pixelSize.width)), height: String(Int(entry.pixelSize.height))))
        tile.toolTip = entry.name.map { "\($0)\n\(size)" } ?? size
        tile.setAccessibilityLabel("\(entry.name ?? String(localized: .historyUnnamed)), \(tile.caption)")
    }

    /// "11 seconds ago", as the user's region writes it.
    private static let age: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        formatter.dateTimeStyle = .named
        return formatter
    }()
}

@MainActor
final class HistoryTile: NSView {
    var picture: NSImage? { didSet { needsDisplay = true } }
    var appIcon: NSImage? { didSet { needsDisplay = true } }
    /// On a recording: over the plate's lower left corner.
    var badge: MediaBadge? { didSet { needsDisplay = true } }
    var caption = "" { didSet { needsDisplay = true } }
    var onRestore: (() -> Void)?
    let restoreButton = NSButton(title: String(localized: .historyRestore), target: nil, action: nil)
    var isSelected = false {
        didSet {
            guard isSelected != oldValue else { return }
            Motion.fadeNextDrawing(of: self)
            restoreButton.isHidden = !isSelected
            needsDisplay = true
            setAccessibilitySelected(isSelected)
        }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        restoreButton.image = Icon.image(HistoryAction.restore.symbol, "", for: .menu)
        restoreButton.imagePosition = .imageLeading
        restoreButton.bezelStyle = .rounded
        restoreButton.controlSize = .small
        restoreButton.target = self
        restoreButton.action = #selector(restorePressed)
        restoreButton.isHidden = true
        addSubview(restoreButton)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    @objc private func restorePressed() { onRestore?() }

    override func layout() {
        super.layout()
        let size = restoreButton.fittingSize
        restoreButton.frame = CGRect(x: ((bounds.width - size.width) / 2).rounded(),
                                     y: ((ChromeDrawing.historyCaptionHeight - size.height) / 2).rounded(), width: size.width, height: size.height)
    }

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
        let side = ChromeDrawing.historyAppIconSide
        appIcon?.draw(in: CGRect(x: plate.maxX - side, y: plate.minY - side / 3, width: side, height: side))
        guard !isSelected else { return }
        let text = NSAttributedString(string: caption, attributes: [
            .font: Typography.toolbarSecondary, .foregroundColor: NSColor.secondaryLabelColor,
        ])
        let size = text.size()
        text.draw(at: CGPoint(x: ((bounds.width - size.width) / 2).rounded(), y: ((ChromeDrawing.historyCaptionHeight - size.height) / 2).rounded()))
    }
}
