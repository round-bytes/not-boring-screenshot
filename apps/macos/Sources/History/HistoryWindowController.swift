import AppKit

/// What can be done with a capture in the history.
enum HistoryAction: String, CaseIterable {
    case restore, copy, save, annotate, pin, showInFinder, delete

    var title: String {
        switch self {
        case .restore: return String(localized: .historyRestore)
        case .copy: return String(localized: .commonCopy)
        case .save: return String(localized: .commonSaveShort)
        case .annotate: return String(localized: .cardAnnotate)
        case .pin: return String(localized: .commonPin)
        case .showInFinder: return String(localized: .cardShowInFinder)
        case .delete: return String(localized: .commonDelete)
        }
    }

    var symbol: String {
        switch self {
        case .restore: return "arrow.uturn.backward"
        case .copy: return "doc.on.doc"
        case .save: return "square.and.arrow.down"
        case .annotate: return "pencil"
        case .pin: return "pin"
        case .showInFinder: return "folder"
        case .delete: return "trash"
        }
    }

    func isAvailable(for entry: HistoryEntry) -> Bool {
        switch self {
        case .showInFinder: return entry.savedURL != nil
        case .annotate, .pin: return !entry.media.isRecording
        case .restore, .copy, .save, .delete: return true
        }
    }
}

/// The chips over the strip: which kind of capture it lists.
enum HistoryFilter: CaseIterable {
    case all, screenshots, videos, gifs

    var title: String {
        switch self {
        case .all: return String(localized: .historyFilterAll)
        case .screenshots: return String(localized: .historyFilterScreenshots)
        case .videos: return String(localized: .historyFilterVideos)
        case .gifs: return String(localized: .historyFilterGifs)
        }
    }

    func includes(_ entry: HistoryEntry) -> Bool {
        switch self {
        case .all: return true
        case .screenshots: return entry.media == .image
        case .videos: return entry.media == .video
        case .gifs: return entry.media == .gif
        }
    }
}

/// The strip's window: borderless, over other windows, and it takes the
/// keyboard. Being borderless it stays out of captures.
final class HistoryPanel: NSPanel {
    var onEscape: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { onEscape?() }
}

/// Capture History: a strip across the top of the screen with past captures,
/// newest first. It goes away when it loses the keyboard.
@MainActor
final class HistoryWindowController: NSWindowController, NSWindowDelegate, NSCollectionViewDataSource, NSMenuItemValidation {
    let grid = HistoryGrid()
    /// Asks before clearing; tests answer.
    var confirmClear: ((@escaping (Bool) -> Void) -> Void)?
    /// The icon of the app with a bundle identifier; tests give their own.
    var appIcon: (String) -> NSImage? = { id in
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: id).map { NSWorkspace.shared.icon(forFile: $0.path) }
    }
    /// The filter chips, in `HistoryFilter`'s order.
    private(set) var chips: [NSButton] = []
    private(set) var filter = HistoryFilter.all
    private let history: HistoryStore
    private let isOff: () -> Bool
    private let performAction: (HistoryAction, HistoryEntry) -> Void
    private let openSettings: () -> Void
    private let scroll = HistoryScrollView()
    private let moreButton = NSButton()
    private let empty = NSStackView()
    private let emptyLabel = NSTextField(labelWithString: "")
    private let emptyNote = NSTextField(wrappingLabelWithString: "")
    private let emptyButton = NSButton(title: String(localized: .settingsRecordingOpenSystemSettings), target: nil, action: nil)
    /// What the strip shows now.
    private(set) var shown: [HistoryEntry] = []
    /// Small pictures of the captures looked at, while the strip is open.
    private var pictures: [UUID: NSImage] = [:]
    /// Changes when an entry's pixels do, so a slower, older read is dropped.
    private var versions: [UUID: Int] = [:]
    /// Between `show` and the strip closing.
    private(set) var isOpen = false
    /// While the question before clearing is up the strip stays.
    private var isAsking = false

    init(history: HistoryStore, isOff: @escaping () -> Bool, perform: @escaping (HistoryAction, HistoryEntry) -> Void,
         openSettings: @escaping () -> Void) {
        self.history = history
        self.isOff = isOff
        performAction = perform
        self.openSettings = openSettings
        let panel = HistoryPanel(contentRect: CGRect(x: 0, y: 0, width: 900, height: ChromeDrawing.historyStripHeight),
                                 styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.title = String(localized: .historyTitle)
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.animationBehavior = .none
        panel.allowsToolTipsWhenApplicationIsInactive = true
        super.init(window: panel)
        panel.delegate = self
        panel.onEscape = { [weak self] in self?.close() }
        buildContent(in: panel)
        history.onChange = { [weak self] in self?.historyChanged($0) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Across the top of `visibleFrame`.
    static func frame(in visibleFrame: CGRect) -> CGRect {
        let inset = ChromeDrawing.historyStripInset, height = ChromeDrawing.historyStripHeight
        return CGRect(x: visibleFrame.minX + inset, y: visibleFrame.maxY - height - inset,
                      width: visibleFrame.width - 2 * inset, height: height)
    }

    private func buildContent(in window: NSWindow) {
        let layout = NSCollectionViewFlowLayout()
        layout.scrollDirection = .horizontal
        layout.itemSize = ChromeDrawing.historyTileSize
        layout.minimumInteritemSpacing = ChromeDrawing.historySpacing
        layout.minimumLineSpacing = ChromeDrawing.historySpacing
        let inset = ChromeDrawing.historyInset
        layout.sectionInset = NSEdgeInsets(top: 0, left: inset, bottom: 0, right: inset)
        grid.collectionViewLayout = layout
        grid.register(HistoryItem.self, forItemWithIdentifier: HistoryItem.identifier)
        grid.dataSource = self
        grid.isSelectable = true
        grid.backgroundColors = [.clear]
        grid.onRestore = { [weak self] in self?.perform(.restore) }
        grid.onDelete = { [weak self] in self?.perform(.delete) }
        grid.onCopy = { [weak self] in self?.perform(.copy) }
        // A recording cannot be annotated: it comes back as a card.
        grid.onOpen = { [weak self] in self?.perform(self?.selection?.media.isRecording == true ? .restore : .annotate) }
        grid.menuForItem = { [weak self] in
            guard let self, self.shown.indices.contains($0) else { return NSMenu() }
            return self.menu(for: self.shown[$0].id)
        }
        scroll.documentView = grid
        scroll.hasHorizontalScroller = true
        scroll.scrollerStyle = .overlay
        scroll.drawsBackground = false

        chips = HistoryFilter.allCases.map { filter in
            let chip = NSButton(title: filter.title, target: self, action: #selector(chipPressed(_:)))
            chip.setButtonType(.pushOnPushOff)
            chip.bezelStyle = .recessed
            chip.state = filter == self.filter ? .on : .off
            return chip
        }
        let chipRow = NSStackView(views: chips)
        chipRow.spacing = ChromeDrawing.capturePanelSpacing
        moreButton.image = Icon.image("ellipsis.circle", String(localized: .historyMore), for: .mode)
        moreButton.imagePosition = .imageOnly
        moreButton.isBordered = false
        moreButton.toolTip = String(localized: .historyMore)
        moreButton.setAccessibilityLabel(String(localized: .historyMore))
        moreButton.target = self
        moreButton.action = #selector(morePressed)

        emptyLabel.font = Typography.toolbarEmphasized
        emptyNote.font = Typography.toolbarSecondary
        emptyNote.textColor = .secondaryLabelColor
        emptyNote.alignment = .center
        emptyNote.preferredMaxLayoutWidth = ChromeDrawing.noticeTextWidth
        emptyButton.target = self
        emptyButton.action = #selector(emptyPressed)
        let icon = NSImageView(image: Icon.image("clock.arrow.circlepath", "", for: .mode) ?? NSImage())
        icon.contentTintColor = .secondaryLabelColor
        empty.orientation = .vertical
        empty.spacing = ChromeDrawing.capturePanelSpacing
        [icon, emptyLabel, emptyNote, emptyButton].forEach(empty.addArrangedSubview)

        let content = NSView(frame: CGRect(origin: .zero, size: window.frame.size))
        for view in [chipRow, moreButton, scroll, empty] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
        }
        let header = ChromeDrawing.historyHeaderHeight
        NSLayoutConstraint.activate([
            chipRow.centerXAnchor.constraint(equalTo: content.centerXAnchor),
            chipRow.centerYAnchor.constraint(equalTo: content.topAnchor, constant: header / 2),
            moreButton.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -inset),
            moreButton.centerYAnchor.constraint(equalTo: chipRow.centerYAnchor),
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor), scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: content.topAnchor, constant: header),
            scroll.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -inset),
            empty.centerXAnchor.constraint(equalTo: content.centerXAnchor), empty.centerYAnchor.constraint(equalTo: scroll.centerYAnchor),
        ])
        window.contentView = Glass.panel(cornerRadius: CornerRadius.floating, content: content)
    }

    // MARK: Showing

    func show() {
        guard let window else { return }
        history.purge()
        let opening = !isOpen
        if opening {
            isOpen = true
            if let screen = NSScreen.underPointer ?? NSScreen.main {
                window.setFrame(Self.frame(in: screen.visibleFrame), display: false)
            }
        }
        reload()
        if opening {
            select(shown.first?.id)
            grid.scroll(.zero)
            if ScreenPresence.isEnabled { window.alphaValue = 0 }
        }
        // Key, but the app in use stays active: activating this one would
        // move the keyboard to another of its windows and close the strip.
        ScreenPresence.show(self)
        window.makeFirstResponder(grid)
        if opening, ScreenPresence.isEnabled { Motion.animate { window.animator().alphaValue = 1 } }
    }

    func windowDidResignKey(_ notification: Notification) {
        guard isOpen, !isAsking, window?.attachedSheet == nil else { return }
        close()
    }

    func windowWillClose(_ notification: Notification) {
        guard isOpen else { return }
        isOpen = false
        // Nothing of the captures stays behind the closed strip.
        shown = []
        pictures = [:]
        grid.reloadData()
    }

    private func historyChanged(_ rewritten: Set<UUID>) {
        for id in rewritten {
            pictures[id] = nil
            versions[id, default: 0] += 1
        }
        reload()
    }

    /// Shows the history as it is; the selection stays on its capture, or in
    /// its place when that one is gone.
    func reload() {
        guard isOpen else { return }
        let selected = selection?.id, place = grid.selectionIndexPaths.first?.item
        shown = history.entries.filter(filter.includes)
        pictures = pictures.filter { picture in history.contains(picture.key) }
        grid.reloadData()
        if let selected, shown.contains(where: { $0.id == selected }) {
            select(selected)
        } else if let place, !shown.isEmpty {
            select(shown[min(place, shown.count - 1)].id)
        } else {
            select(nil)
        }
        let off = isOff(), nothing = history.entries.isEmpty
        empty.isHidden = !shown.isEmpty
        scroll.isHidden = shown.isEmpty
        emptyLabel.stringValue = off ? String(localized: .historyOff)
            : nothing ? String(localized: .historyEmpty) : String(localized: .historyEmptyFiltered)
        emptyNote.stringValue = off ? String(localized: .historyOffNote) : String(localized: .historyEmptyNote)
        emptyNote.isHidden = !off && !nothing
        emptyButton.isHidden = !off
    }

    var emptyTitle: String? { empty.isHidden ? nil : emptyLabel.stringValue }
    var emptyButtonTitle: String? { empty.isHidden || emptyButton.isHidden ? nil : emptyButton.title }
    func pressEmptyButton() { emptyButton.performClick(nil) }
    @objc private func emptyPressed() { openSettings() }

    // MARK: Filters and the menu

    func show(_ filter: HistoryFilter) {
        self.filter = filter
        for (chip, of) in zip(chips, HistoryFilter.allCases) { chip.state = of == filter ? .on : .off }
        reload()
        if selection == nil { select(shown.first?.id) }
    }

    @objc private func chipPressed(_ sender: NSButton) {
        guard let index = chips.firstIndex(of: sender) else { return }
        show(HistoryFilter.allCases[index])
        window?.makeFirstResponder(grid)
    }

    /// The "…" menu.
    func moreMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.addItem(ActionMenuItem(title: String(localized: .historySettings), image: nil) { [weak self] in self?.openSettings() })
        let clear = ActionMenuItem(title: String(localized: .historyClearEllipsis), image: nil) { [weak self] in self?.clearHistory(nil) }
        clear.isEnabled = !history.entries.isEmpty
        menu.addItem(clear)
        return menu
    }

    @objc private func morePressed() { ScreenPresence.popUp(moreMenu(), below: moreButton) }

    // MARK: Selection and actions

    private(set) var selection: HistoryEntry? {
        get {
            guard let index = grid.selectionIndexPaths.first?.item, shown.indices.contains(index) else { return nil }
            return shown[index]
        }
        set { select(newValue?.id) }
    }

    func select(_ id: UUID?) {
        guard let index = shown.firstIndex(where: { $0.id == id }) else { return grid.selectionIndexPaths = [] }
        grid.selectionIndexPaths = [IndexPath(item: index, section: 0)]
    }

    private func perform(_ action: HistoryAction) {
        guard let entry = selection, action.isAvailable(for: entry) else { return }
        performAction(action, entry)
    }

    func menu(for id: UUID) -> NSMenu {
        let menu = NSMenu()
        guard let entry = shown.first(where: { $0.id == id }) else { return menu }
        for action in HistoryAction.allCases where action.isAvailable(for: entry) {
            if [.annotate, .delete].contains(action) { menu.addItem(.separator()) }
            menu.addItem(ActionMenuItem(title: action.title, image: Icon.image(action.symbol, action.title, for: .menu)) { [weak self] in
                self?.performAction(action, entry)
            })
        }
        return menu
    }

    /// Edit › Copy.
    @objc func copy(_ sender: Any?) { perform(.copy) }

    /// Edit › Delete.
    @objc func delete(_ sender: Any?) { perform(.delete) }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool { selection != nil }

    @objc func clearHistory(_ sender: Any?) {
        let ask = confirmClear ?? { [weak self] in self?.askToClear($0) }
        ask { [weak self] in if $0 { self?.history.clear() } }
    }

    private func askToClear(_ answer: @escaping (Bool) -> Void) {
        guard let window else { return }
        let alert = NSAlert()
        alert.messageText = String(localized: .historyClearQuestion)
        alert.informativeText = String(localized: .historyClearDetail)
        alert.addButton(withTitle: String(localized: .historyClear)).hasDestructiveAction = true
        alert.addButton(withTitle: String(localized: .commonCancel))
        isAsking = true
        ScreenPresence.beginSheet(alert, for: window) { [weak self] in
            self?.isAsking = false
            answer($0 == .alertFirstButtonReturn)
        }
    }

    // MARK: Row

    func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int { shown.count }

    func collectionView(_ collectionView: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
        let item = collectionView.makeItem(withIdentifier: HistoryItem.identifier, for: indexPath)
        guard let item = item as? HistoryItem, shown.indices.contains(indexPath.item) else { return item }
        let entry = shown[indexPath.item]
        item.show(entry, picture: pictures[entry.id], appIcon: entry.sourceApp.flatMap(appIcon)) { [weak self] in
            self?.select(entry.id)
            self?.perform(.restore)
        }
        if pictures[entry.id] == nil {
            Task { [weak self, weak item] in
                let picture = await self?.thumbnail(for: entry.id)
                if item?.entryID == entry.id { item?.picture = picture }
            }
        }
        return item
    }

    /// A small picture of the capture, read off the main thread.
    func thumbnail(for id: UUID) async -> NSImage? {
        if let picture = pictures[id] { return picture }
        guard let entry = shown.first(where: { $0.id == id }) else { return nil }
        let version = versions[id, default: 0], url = history.fileURL(for: id), media = entry.media, size = entry.pointSize
        let scale = window?.backingScaleFactor ?? 2
        let shown = await Task.detached(priority: .userInitiated) {
            try? PosterFrame.card(for: url, media: media, pointSize: size, in: ChromeDrawing.historyTileSize, scale: scale)
        }.value
        guard let shown else { return nil }
        guard version == versions[id, default: 0] else { return await thumbnail(for: id) }
        let picture = NSImage(cgImage: shown.image, size: shown.size)
        if isOpen { pictures[id] = picture }
        return picture
    }
}
