import AppKit

/// What can be done with a capture in the history.
enum HistoryAction: String, CaseIterable {
    case restore, copy, save, annotate, pin, showInFinder, delete

    var title: String {
        switch self {
        case .restore: return String(localized: .historyRestore)
        case .copy: return String(localized: .commonCopy)
        case .save: return String(localized: .commonSaveShort)
        case .annotate: return String(localized: .commonOpenAnnotationTool)
        case .pin: return String(localized: .commonPinToScreen)
        case .showInFinder: return String(localized: .cardShowInFinder)
        case .delete: return String(localized: .commonDelete)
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
final class HistoryWindowController: NSWindowController, NSWindowDelegate, NSCollectionViewDataSource, NSCollectionViewDelegate,
    NSMenuItemValidation {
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
    private let retention: () -> HistoryRetention
    private let setRetention: (HistoryRetention) -> Void
    private let performAction: (HistoryAction, HistoryEntry) -> Void
    private let openSettings: () -> Void
    private let scroll = HistoryScrollView()
    private let moreButton = HistoryMoreButton()
    /// A large look at the chosen capture, under the strip.
    let quickLook = CardPreview()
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

    init(history: HistoryStore, retention: @escaping () -> HistoryRetention, setRetention: @escaping (HistoryRetention) -> Void,
         perform: @escaping (HistoryAction, HistoryEntry) -> Void,
         openSettings: @escaping () -> Void) {
        self.history = history
        self.retention = retention
        self.setRetention = setRetention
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
        panel.onEscape = { [weak self] in self?.escape() }
        buildContent(in: panel)
        history.onChange = { [weak self] in self?.historyChanged($0) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Across the top of `visibleFrame`.
    static func frame(in visibleFrame: CGRect) -> CGRect {
        let inset = ChromeDrawing.historyStripInset, height = ChromeDrawing.historyStripHeight
        return CGRect(x: visibleFrame.minX + inset, y: visibleFrame.maxY - height - ChromeDrawing.historyStripTop,
                      width: visibleFrame.width - 2 * inset, height: height)
    }

    private func buildContent(in window: NSWindow) {
        let layout = NSCollectionViewFlowLayout()
        layout.scrollDirection = .horizontal
        layout.itemSize = ChromeDrawing.historyTileSize
        layout.minimumInteritemSpacing = ChromeDrawing.historySpacing
        layout.minimumLineSpacing = ChromeDrawing.historySpacing
        let inset = ChromeDrawing.historySpacing
        layout.sectionInset = NSEdgeInsets(top: 0, left: inset, bottom: 0, right: inset)
        grid.collectionViewLayout = layout
        grid.register(HistoryItem.self, forItemWithIdentifier: HistoryItem.identifier)
        grid.dataSource = self
        grid.delegate = self
        grid.isSelectable = true
        grid.backgroundColors = [.clear]
        grid.onRestore = { [weak self] in self?.perform(.restore) }
        grid.onDelete = { [weak self] in self?.perform(.delete) }
        grid.onCopy = { [weak self] in self?.perform(.copy) }
        grid.onAnnotate = { [weak self] in self?.perform(.annotate) }
        grid.onQuickLook = { [weak self] in self?.toggleQuickLook() }
        // A recording cannot be annotated: it comes back as a card.
        grid.onOpen = { [weak self] in self?.perform(self?.selection?.media.isRecording == true ? .restore : .annotate) }
        grid.menuForItem = { [weak self] in
            guard let self, self.shown.indices.contains($0) else { return NSMenu() }
            return self.menu(for: self.shown[$0].id)
        }
        scroll.documentView = grid
        scroll.hasHorizontalScroller = false
        scroll.drawsBackground = false

        chips = HistoryFilter.allCases.map { filter in
            let chip = HistoryButton.chip(filter.title)
            chip.target = self
            chip.action = #selector(chipPressed(_:))
            chip.state = filter == self.filter ? .on : .off
            return chip
        }
        let chipRow = NSStackView(views: chips)
        chipRow.spacing = ChromeDrawing.historyChipSpacing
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
            chipRow.centerYAnchor.constraint(equalTo: content.topAnchor, constant: ChromeDrawing.historyChipMiddle),
            moreButton.centerXAnchor.constraint(equalTo: content.trailingAnchor, constant: -ChromeDrawing.historyMoreInset),
            moreButton.centerYAnchor.constraint(equalTo: chipRow.centerYAnchor),
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor), scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: content.topAnchor, constant: header),
            scroll.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            empty.centerXAnchor.constraint(equalTo: content.centerXAnchor), empty.centerYAnchor.constraint(equalTo: scroll.centerYAnchor),
        ])
        window.contentView = Glass.panel(cornerRadius: ChromeDrawing.historyCornerRadius, content: content)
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
        quickLook.close()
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
        followSelection()
        let off = retention() == .never, nothing = history.entries.isEmpty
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
        menu.addHeading(String(localized: .historyKeep))
        for choice in HistoryRetention.allCases {
            menu.addItem(ActionMenuItem(title: choice.title, checked: choice == retention()) { [weak self] in self?.keep(choice) })
        }
        menu.addItem(.separator())
        let clear = ActionMenuItem(title: String(localized: .historyClearEllipsis), image: nil) { [weak self] in self?.clearHistory(nil) }
        clear.isEnabled = !history.entries.isEmpty
        menu.addItem(clear)
        return menu
    }

    /// Keeps captures this long from now on. To keep none clears the history,
    /// so that asks first, as Clear does.
    private func keep(_ choice: HistoryRetention) {
        guard choice != retention() else { return }
        let change = { [weak self] in
            self?.setRetention(choice)
            self?.reload()
        }
        guard choice == .never, !history.entries.isEmpty else { return change() }
        askBeforeClearing { if $0 { change() } }
    }

    private func askBeforeClearing(_ answer: @escaping (Bool) -> Void) {
        confirmClear.map { $0(answer) } ?? askToClear(answer)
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
        func add(_ action: HistoryAction, _ key: String = "", modifiers: NSEvent.ModifierFlags = []) {
            guard action.isAvailable(for: entry) else { return }
            menu.addItem(ActionMenuItem(title: action.title, key: key, modifiers: modifiers) { [weak self] in self?.performAction(action, entry) })
        }
        add(.annotate, "e", modifiers: .command)
        add(.pin)
        menu.addItem(ActionMenuItem(title: String(localized: .historyQuickLook), key: " ", modifiers: []) { [weak self] in self?.showQuickLook(entry) })
        menu.addItem(.separator())
        add(.copy, "c", modifiers: .command)
        add(.restore, "\r")
        add(.save)
        add(.showInFinder)
        menu.addItem(.separator())
        add(.delete, "\u{8}")
        return menu
    }

    // MARK: Quick Look

    private func toggleQuickLook() {
        guard quickLook.captureID == nil else { return quickLook.close() }
        selection.map(showQuickLook)
    }

    private func showQuickLook(_ entry: HistoryEntry) {
        guard let window, let area = (window.screen ?? NSScreen.main)?.visibleFrame,
              let frame = Self.quickLookFrame(for: entry.pointSize, under: window.frame, in: area) else { return }
        quickLook.show(entry.id, file: history.fileURL(for: entry.id), media: entry.media, at: frame)
    }

    /// While it is open it shows whichever capture is chosen.
    private func followSelection() {
        guard let shown = quickLook.captureID, shown != selection?.id else { return }
        selection.map(showQuickLook) ?? quickLook.close()
    }

    /// Esc puts the large look away first, then the strip.
    private func escape() {
        quickLook.captureID == nil ? close() : quickLook.close()
    }

    /// Centred in what the strip leaves of the screen, whole, and no larger
    /// than the capture is; nil without room for one.
    static func quickLookFrame(for size: CGSize, under strip: CGRect, in visibleFrame: CGRect) -> CGRect? {
        let inset = ChromeDrawing.historyStripInset
        let room = CGRect(x: visibleFrame.minX, y: visibleFrame.minY, width: visibleFrame.width, height: strip.minY - visibleFrame.minY)
            .insetBy(dx: inset, dy: inset / 2)
        guard !room.isNull, room.width > 0, room.height > 0, size.width > 0, size.height > 0 else { return nil }
        let zoom = min(1, room.width / size.width, room.height / size.height)
        let shown = CGSize(width: (size.width * zoom).rounded(), height: (size.height * zoom).rounded())
        return CGRect(x: (room.midX - shown.width / 2).rounded(), y: (room.midY - shown.height / 2).rounded(), width: shown.width, height: shown.height)
    }

    func collectionView(_ collectionView: NSCollectionView, didSelectItemsAt indexPaths: Set<IndexPath>) { followSelection() }

    /// Edit › Copy.
    @objc func copy(_ sender: Any?) { perform(.copy) }

    /// Edit › Delete.
    @objc func delete(_ sender: Any?) { perform(.delete) }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool { selection != nil }

    @objc func clearHistory(_ sender: Any?) {
        askBeforeClearing { [weak self] in if $0 { self?.history.clear() } }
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
            let shown = HistoryTileLayout.shown(of: size, in: ChromeDrawing.historyPictureSize)
            return try? PosterFrame.part(shown.part, of: url, media: media, pointSize: size, zoom: shown.zoom, scale: scale)
        }.value
        guard let shown else { return nil }
        guard version == versions[id, default: 0] else { return await thumbnail(for: id) }
        let picture = NSImage(cgImage: shown.image, size: shown.size)
        if isOpen { pictures[id] = picture }
        return picture
    }
}
