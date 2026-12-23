import AppKit

/// Shows one notice at a time near the top of the screen, for a moment.
@MainActor
final class NoticeController: TextNoticePresenting {
    static let duration: TimeInterval = 2.5
    private(set) var panel: NoticePanel?
    private let screen: () -> CGRect
    private let open: (URL) -> Void
    private let after: (TimeInterval, @escaping () -> Void) -> Void

    /// `screen` is the part of the screen to use, free of the menu bar.
    init(screen: @escaping () -> CGRect = { (NSScreen.underPointer ?? NSScreen.main)?.visibleFrame ?? .zero },
         open: @escaping (URL) -> Void = { NSWorkspace.shared.open($0) },
         after: @escaping (TimeInterval, @escaping () -> Void) -> Void = { delay, run in
             DispatchQueue.main.asyncAfter(deadline: .now() + delay) { MainActor.assumeIsolated { run() } }
         }) {
        self.screen = screen
        self.open = open
        self.after = after
    }

    func show(_ notice: TextNotice) {
        dismiss()
        let panel = NoticePanel(notice)
        panel.onClick = { [weak self] in self?.dismiss() }
        panel.onOpen = { [weak self] in
            self?.open($0)
            self?.dismiss()
        }
        let area = screen(), size = panel.frame.size
        panel.place(CGRect(x: (area.midX - size.width / 2).rounded(), y: area.maxY - ChromeDrawing.capturePanelGap - size.height,
                           width: size.width, height: size.height))
        self.panel = panel
        ScreenPresence.orderFront(panel)
        NSAccessibility.post(element: panel, notification: .announcementRequested,
                             userInfo: [.announcement: "\(panel.title). \(panel.preview)", .priority: NSAccessibilityPriorityLevel.high.rawValue])
        after(Self.duration) { [weak self, weak panel] in
            guard let self, let panel, self.panel === panel else { return }
            self.dismiss()
        }
    }

    private func dismiss() {
        guard let panel else { return }
        self.panel = nil
        guard panel.isVisible else { return }
        panel.ignoresMouseEvents = true
        Motion.animate({ panel.animator().alphaValue = 0 }, completion: { panel.orderOut(nil) })
    }
}

/// A glass panel with a symbol, a title, the text's beginning and, for a
/// web address, Open. A click anywhere else dismisses it.
@MainActor
final class NoticePanel: CapturePanel {
    var onClick: (() -> Void)? {
        get { content.onClick }
        set { content.onClick = newValue }
    }
    var onOpen: ((URL) -> Void)?
    /// The text on one line, at most 80 characters of it.
    let preview: String
    private(set) var openButton: PillButton?
    private let content = NoticeView()

    init(_ notice: TextNotice) {
        let title: String
        var link: URL?
        switch notice {
        case let .copied(text, url):
            title = "Text copied"
            preview = Self.shorten(text)
            link = url
        case .nothingFound:
            title = "No text found"
            preview = "The clipboard is unchanged."
        }
        if let link {
            let button = PillButton(name: "Open \(link.absoluteString)", parts: [.text("Open")], accent: true)
            button.body.worksWhileInactive = true
            openButton = button
        }
        content.fill(title: title, preview: preview, button: openButton)
        super.init(content: content)
        self.title = title
        if let link { openButton?.onPress = { [weak self] in self?.onOpen?(link) } }
    }

    func click() { content.onClick?() }

    static func shorten(_ text: String) -> String {
        let line = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return line.count > 80 ? line.prefix(80).trimmingCharacters(in: .whitespaces) + "…" : line
    }
}

@MainActor
private final class NoticeView: NSView {
    var onClick: (() -> Void)?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { onClick?() }

    /// Lays the parts out in a row and takes the size they need.
    func fill(title: String, preview: String, button: PillButton?) {
        let inset = ChromeDrawing.noticeInset, gap = ChromeDrawing.capturePanelGap
        let icon = NSImageView(image: Icon.image(.recognizeText, "", for: .mode) ?? NSImage())
        icon.contentTintColor = .labelColor
        let titleLabel = label(title, Typography.toolbarEmphasized, .labelColor)
        let previewLabel = label(preview, Typography.toolbarSecondary, .secondaryLabelColor)
        previewLabel.maximumNumberOfLines = 2
        previewLabel.lineBreakMode = .byWordWrapping
        previewLabel.cell?.truncatesLastVisibleLine = true
        previewLabel.preferredMaxLayoutWidth = ChromeDrawing.noticeTextWidth
        let titleSize = titleLabel.fittingSize, previewSize = previewLabel.fittingSize
        let textWidth = max(titleSize.width, previewSize.width).rounded(.up)
        let height = inset * 2 + titleSize.height + previewSize.height
        let iconSize = icon.fittingSize
        icon.frame = CGRect(x: inset, y: (height - iconSize.height) / 2, width: iconSize.width, height: iconSize.height)
        let x = icon.frame.maxX + gap
        titleLabel.frame = CGRect(x: x, y: height - inset - titleSize.height, width: textWidth, height: titleSize.height)
        previewLabel.frame = CGRect(x: x, y: inset, width: textWidth, height: previewSize.height)
        [icon, titleLabel, previewLabel].forEach(addSubview)
        var right = x + textWidth
        if let button {
            button.frame = CGRect(x: right + gap, y: (height - ChromeDrawing.pillHeight) / 2, width: button.naturalWidth,
                                  height: ChromeDrawing.pillHeight)
            addSubview(button)
            right = button.frame.maxX
        }
        frame = CGRect(x: 0, y: 0, width: right + inset, height: height)
    }

    private func label(_ text: String, _ font: NSFont, _ color: NSColor) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: text)
        label.isSelectable = false
        label.font = font
        label.textColor = color
        return label
    }

    /// The labels let clicks through to the notice.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return hit is NSTextField || hit is NSImageView ? self : hit
    }
}
