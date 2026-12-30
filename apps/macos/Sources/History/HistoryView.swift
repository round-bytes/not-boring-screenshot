import AppKit

/// The row of captures: it turns its keys, a double click and a right click
/// into requests.
@MainActor
final class HistoryGrid: NSCollectionView {
    var onRestore: (() -> Void)?
    var onDelete: (() -> Void)?
    /// ⌘C and ⌘E: handled here, as the app is not the active one while the
    /// strip is up.
    var onCopy: (() -> Void)?
    var onAnnotate: (() -> Void)?
    /// The space bar.
    var onQuickLook: (() -> Void)?
    /// A double click.
    var onOpen: (() -> Void)?
    /// The menu for the capture at an index.
    var menuForItem: ((Int) -> NSMenu)?

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard window?.firstResponder === self, event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
              let request = ["c": onCopy, "e": onAnnotate][event.charactersIgnoringModifiers?.lowercased() ?? ""] ?? nil
        else { return super.performKeyEquivalent(with: event) }
        request()
        return true
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 36, 76: onRestore?()                                // Return, Enter
        case 49: onQuickLook?()                                  // Space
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

/// One capture: its picture, filling the tile, the icon of the app it was
/// taken in, and its age. The chosen one offers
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
        tile.footer = MediaFooter(media: entry.media, duration: entry.duration, fileSize: nil)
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
    /// On a recording: along the foot of the picture.
    var footer: MediaFooter? { didSet { needsDisplay = true } }
    var caption = "" { didSet { needsDisplay = true } }
    var onRestore: (() -> Void)?
    let restoreButton = HistoryButton.restore()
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
        let size = restoreButton.intrinsicContentSize
        restoreButton.frame = CGRect(x: (bounds.width - size.width) / 2, y: ChromeDrawing.historyRestoreMiddle - size.height / 2,
                                     width: size.width, height: size.height)
    }

    /// Where the picture is.
    private var plate: CGRect {
        let size = ChromeDrawing.historyPictureSize
        return CGRect(x: (bounds.width - size.width) / 2, y: ChromeDrawing.historyPictureBottom,
                      width: size.width, height: size.height)
    }

    private static let shadow: NSShadow = {
        let shadow = NSShadow()
        shadow.shadowColor = .black.withAlphaComponent(0.25)
        shadow.shadowBlurRadius = 8
        shadow.shadowOffset = NSSize(width: 0, height: -3)
        return shadow
    }()

    override func draw(_ dirtyRect: NSRect) {
        let plate = plate, radius = ChromeDrawing.historyPictureRadius
        let shape = NSBezierPath.continuous(plate, radius: radius)
        NSGraphicsContext.saveGraphicsState()
        Self.shadow.set()
        NSColor.underPageBackgroundColor.setFill()
        shape.fill()
        NSGraphicsContext.restoreGraphicsState()

        NSGraphicsContext.saveGraphicsState()
        shape.addClip()
        if let picture, picture.size.width > 0, picture.size.height > 0 {
            NSGraphicsContext.current?.imageInterpolation = .high
            picture.draw(in: plate)
        }
        if let footer {
            footer.setFrameSize(CGSize(width: plate.width, height: MediaFooter.height))
            let place = NSAffineTransform()
            place.translateX(by: plate.minX, yBy: plate.minY)
            place.concat()
            footer.draw(footer.bounds)
        }
        NSGraphicsContext.restoreGraphicsState()

        let edge = NSBezierPath.continuous(plate.insetBy(dx: 0.5, dy: 0.5), radius: radius - 0.5)
        Glass.outlinedEdge.setStroke()
        edge.stroke()
        if isSelected {
            let out = ChromeDrawing.historyRingGap + ChromeDrawing.historyRingWidth / 2
            let ring = NSBezierPath.continuous(plate.insetBy(dx: -out, dy: -out), radius: radius + out)
            ring.lineWidth = ChromeDrawing.historyRingWidth
            NSColor.controlAccentColor.setStroke()
            ring.stroke()
        }
        let side = ChromeDrawing.historyAppIconSide
        appIcon?.draw(in: CGRect(x: plate.maxX - side, y: plate.minY - side / 3, width: side, height: side))
        guard !isSelected else { return }
        let text = NSAttributedString(string: caption, attributes: [
            .font: Typography.history, .foregroundColor: NSColor.secondaryLabelColor,
        ])
        let size = text.size()
        text.draw(at: CGPoint(x: (bounds.width - size.width) / 2, y: ChromeDrawing.historyCaptionMiddle - size.height / 2))
    }
}
