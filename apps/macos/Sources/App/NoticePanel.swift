import AppKit

/// A few words about something that just happened.
struct Notice {
    struct Action {
        let title: String
        /// What it does, in full.
        let name: String
        let run: () -> Void
    }

    /// An empty detail leaves the title alone.
    let title: String, detail: String
    let role: Icon.Role
    var action: Action?
    var seconds = Notice.brief
    /// The detail wraps to this many lines at most.
    var lines = 2
    /// Nil for news that is neither. `NoticeOutcomes` has the ready-made ones.
    var outcome: Outcome?

    /// How long a notice stays: a word at a glance, one with a button to
    /// reach, and a sentence to read.
    static let brief: TimeInterval = 2.5
    static let actionable: TimeInterval = 5
    static let long: TimeInterval = 8
}

@MainActor
protocol NoticePresenting: AnyObject {
    func show(_ notice: Notice)
}

/// Shows one notice at a time near the top of the screen, for a moment.
@MainActor
final class NoticeController: NoticePresenting, TextNoticePresenting {
    private(set) var panel: NoticePanel?
    private let screen: () -> CGRect
    private let open: (URL) -> Void
    private let after: Later.Runner

    /// `screen` is the part of the screen to use, free of the menu bar.
    init(screen: @escaping () -> CGRect = { (NSScreen.underPointer ?? NSScreen.main)?.visibleFrame ?? .zero },
         open: @escaping (URL) -> Void = { NSWorkspace.shared.open($0) },
         after: @escaping Later.Runner = Later.onMain) {
        self.screen = screen
        self.open = open
        self.after = after
    }

    func show(_ notice: TextNotice) {
        switch notice {
        case let .copied(text, link):
            let action = link.map { link in Notice.Action(title: String(localized: .noticeOpen), name: String(localized: .noticeOpenLink(link: link.absoluteString))) { [open] in open(link) } }
            show(.success(String(localized: .noticeTextCopied), Self.shorten(text), action: action))
        case .nothingFound:
            show(Notice(title: String(localized: .noticeNoTextFound), detail: String(localized: .noticeClipboardUnchanged), role: .recognizeText))
        }
    }

    func show(_ notice: Notice) {
        dismiss()
        let panel = NoticePanel(notice)
        panel.onClick = { [weak self] in self?.dismiss() }
        let area = screen(), size = panel.frame.size
        panel.place(CGRect(x: (area.midX - size.width / 2).rounded(), y: area.maxY - ChromeDrawing.capturePanelGap - size.height,
                           width: size.width, height: size.height))
        self.panel = panel
        ScreenPresence.orderFront(panel)
        let announcement = panel.preview.isEmpty ? panel.title : "\(panel.title). \(panel.preview)"
        NSAccessibility.post(element: panel, notification: .announcementRequested,
                             userInfo: [.announcement: announcement, .priority: NSAccessibilityPriorityLevel.high.rawValue])
        after(notice.seconds) { [weak self, weak panel] in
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

    /// `text` on one line, at most 80 characters of it.
    static func shorten(_ text: String) -> String {
        let line = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return line.count > 80 ? line.prefix(80).trimmingCharacters(in: .whitespaces) + "…" : line
    }
}

/// A glass panel with a symbol, a title, a line or two under it and perhaps
/// a button. A click dismisses it.
@MainActor
final class NoticePanel: CapturePanel {
    var onClick: (() -> Void)? {
        get { content.onClick }
        set { content.onClick = newValue }
    }
    /// What is under the title.
    let preview: String
    private(set) var openButton: PillButton?
    private let content = NoticeView()

    init(_ notice: Notice) {
        preview = notice.detail
        if let action = notice.action {
            let button = PillButton(name: action.name, parts: [.text(action.title)], accent: true)
            button.body.worksWhileInactive = true
            openButton = button
        }
        content.fill(notice, button: openButton)
        super.init(content: content)
        title = notice.title
        openButton?.onPress = { [weak self] in
            notice.action?.run()
            self?.click()
        }
    }

    func click() { content.onClick?() }
}

@MainActor
private final class NoticeView: NSView {
    var onClick: (() -> Void)?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { onClick?() }

    /// Lays the parts out in a row and takes the size they need.
    func fill(_ notice: Notice, button: PillButton?) {
        let inset = ChromeDrawing.noticeInset, gap = ChromeDrawing.capturePanelGap
        let icon = NSImageView(image: Icon.image(notice.role, "", for: .mode) ?? NSImage())
        icon.contentTintColor = notice.outcome?.tint ?? .labelColor
        let titleLabel = label(notice.title, Typography.toolbarEmphasized, .labelColor)
        let previewLabel = label(notice.detail, Typography.toolbarSecondary, .secondaryLabelColor)
        previewLabel.maximumNumberOfLines = notice.lines
        previewLabel.lineBreakMode = .byWordWrapping
        previewLabel.cell?.truncatesLastVisibleLine = true
        previewLabel.preferredMaxLayoutWidth = ChromeDrawing.noticeTextWidth
        let hasDetail = !notice.detail.isEmpty
        let titleSize = titleLabel.fittingSize, previewSize = hasDetail ? previewLabel.fittingSize : .zero
        let textWidth = max(titleSize.width, previewSize.width).rounded(.up)
        let height = inset * 2 + titleSize.height + previewSize.height
        let iconSize = icon.fittingSize
        icon.frame = CGRect(x: inset, y: (height - iconSize.height) / 2, width: iconSize.width, height: iconSize.height)
        let x = icon.frame.maxX + gap
        titleLabel.frame = CGRect(x: x, y: height - inset - titleSize.height, width: textWidth, height: titleSize.height)
        previewLabel.frame = CGRect(x: x, y: inset, width: textWidth, height: previewSize.height)
        [icon, titleLabel].forEach(addSubview)
        if hasDetail { addSubview(previewLabel) }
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
