import AppKit
import ImageIO

/// What can be done with a capture in the history.
enum HistoryAction: String, CaseIterable {
    case restore, copy, save, annotate, pin, showInFinder, delete

    var title: String {
        switch self {
        case .restore: return "Restore"
        case .copy: return "Copy"
        case .save: return "Save"
        case .annotate: return "Annotate"
        case .pin: return "Pin"
        case .showInFinder: return "Show in Finder"
        case .delete: return "Delete"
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
        self != .showInFinder || entry.savedURL != nil
    }
}

/// The Capture History window: a grid of past captures, newest first.
@MainActor
final class HistoryWindowController: NSWindowController, NSWindowDelegate, NSCollectionViewDataSource, NSToolbarDelegate, NSToolbarItemValidation,
    NSMenuItemValidation {
    let grid = HistoryGrid()
    /// Asks before clearing; tests answer.
    var confirmClear: ((@escaping (Bool) -> Void) -> Void)?
    private let history: HistoryStore
    private let isOff: () -> Bool
    private let performAction: (HistoryAction, HistoryEntry) -> Void
    private let openSettings: () -> Void
    private let onOpen: () -> Void
    private let onClose: () -> Void
    private let scroll = NSScrollView()
    private let empty = NSStackView()
    private let emptyLabel = NSTextField(labelWithString: "")
    private let emptyNote = NSTextField(wrappingLabelWithString: "")
    private let emptyButton = NSButton(title: "Open Settings", target: nil, action: nil)
    /// What the grid shows now.
    private(set) var shown: [HistoryEntry] = []
    /// Small pictures of the captures looked at, while the window is open.
    private var pictures: [UUID: NSImage] = [:]
    /// Changes when an entry's pixels do, so a slower, older read is dropped.
    private var versions: [UUID: Int] = [:]
    /// Between `show` and the window closing.
    private(set) var isOpen = false

    private static let clearIdentifier = NSToolbarItem.Identifier("clear")

    init(history: HistoryStore, isOff: @escaping () -> Bool, perform: @escaping (HistoryAction, HistoryEntry) -> Void,
         openSettings: @escaping () -> Void, onOpen: @escaping () -> Void, onClose: @escaping () -> Void) {
        self.history = history
        self.isOff = isOff
        performAction = perform
        self.openSettings = openSettings
        self.onOpen = onOpen
        self.onClose = onClose
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: ChromeDrawing.historyWindowSize),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: true)
        window.title = "Capture History"
        window.isReleasedWhenClosed = false
        window.contentMinSize = ChromeDrawing.historyWindowMinSize
        super.init(window: window)
        window.delegate = self
        buildContent(in: window)
        let toolbar = NSToolbar(identifier: "CaptureHistory")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = false
        window.toolbar = toolbar
        window.toolbarStyle = .unified
        history.onChange = { [weak self] in self?.historyChanged($0) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private func buildContent(in window: NSWindow) {
        let layout = NSCollectionViewFlowLayout()
        layout.itemSize = ChromeDrawing.historyTileSize
        layout.minimumInteritemSpacing = ChromeDrawing.historySpacing
        layout.minimumLineSpacing = ChromeDrawing.historySpacing
        let inset = ChromeDrawing.historyInset
        layout.sectionInset = NSEdgeInsets(top: inset, left: inset, bottom: inset, right: inset)
        grid.collectionViewLayout = layout
        grid.register(HistoryItem.self, forItemWithIdentifier: HistoryItem.identifier)
        grid.dataSource = self
        grid.isSelectable = true
        grid.backgroundColors = [.clear]
        grid.onRestore = { [weak self] in self?.perform(.restore) }
        grid.onDelete = { [weak self] in self?.perform(.delete) }
        grid.menuForItem = { [weak self] in
            guard let self, self.shown.indices.contains($0) else { return NSMenu() }
            return self.menu(for: self.shown[$0].id)
        }
        scroll.documentView = grid
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false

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

        guard let content = window.contentView else { return }
        for view in [scroll, empty] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
        }
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor), scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: content.topAnchor), scroll.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            empty.centerXAnchor.constraint(equalTo: content.centerXAnchor), empty.centerYAnchor.constraint(equalTo: content.centerYAnchor),
        ])
    }

    // MARK: Showing

    func show() {
        guard let window else { return }
        history.purge()
        if !isOpen {
            isOpen = true
            onOpen()
            window.center()
        }
        reload()
        ScreenPresence.show(self)
        ScreenPresence.activateApp()
        window.makeFirstResponder(grid)
    }

    func windowWillClose(_ notification: Notification) {
        guard isOpen else { return }
        isOpen = false
        // Nothing of the captures stays behind the closed window.
        shown = []
        pictures = [:]
        grid.reloadData()
        onClose()
    }

    private func historyChanged(_ rewritten: Set<UUID>) {
        for id in rewritten {
            pictures[id] = nil
            versions[id, default: 0] += 1
        }
        reload()
    }

    /// Shows the history as it is; the selection stays on its capture.
    func reload() {
        guard isOpen else { return }
        let selected = selection?.id
        shown = history.entries
        pictures = pictures.filter { picture in shown.contains { $0.id == picture.key } }
        grid.reloadData()
        select(selected)
        let off = isOff()
        empty.isHidden = !shown.isEmpty
        scroll.isHidden = shown.isEmpty
        emptyLabel.stringValue = off ? "Capture history is off" : "No captures yet"
        emptyNote.stringValue = off ? "Choose how long to keep captures in Settings › Advanced." : "The captures you take are kept here for a while, on this Mac only."
        emptyButton.isHidden = !off
        window?.toolbar?.validateVisibleItems()
    }

    var emptyTitle: String? { empty.isHidden ? nil : emptyLabel.stringValue }
    var emptyButtonTitle: String? { empty.isHidden || emptyButton.isHidden ? nil : emptyButton.title }
    func pressEmptyButton() { emptyButton.performClick(nil) }
    @objc private func emptyPressed() { openSettings() }

    // MARK: Selection and actions

    private var selection: HistoryEntry? {
        guard let index = grid.selectionIndexPaths.first?.item, shown.indices.contains(index) else { return nil }
        return shown[index]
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
        alert.messageText = "Clear the capture history?"
        alert.informativeText = "Every capture in it is deleted from this Mac. Files you saved elsewhere are kept."
        alert.addButton(withTitle: "Clear History").hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        ScreenPresence.beginSheet(alert, for: window) { answer($0 == .alertFirstButtonReturn) }
    }

    // MARK: Toolbar

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        HistoryAction.allCases.map { NSToolbarItem.Identifier($0.rawValue) } + [.flexibleSpace, Self.clearIdentifier]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { toolbarDefaultItemIdentifiers(toolbar) }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier identifier: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        let item = NSToolbarItem(itemIdentifier: identifier)
        item.target = self
        item.isBordered = true
        if let action = HistoryAction(rawValue: identifier.rawValue) {
            item.label = action.title
            item.image = Icon.image(action.symbol, action.title, for: .tab)
            item.action = #selector(toolbarPressed(_:))
        } else {
            item.label = "Clear History…"
            item.title = item.label
            item.action = #selector(clearHistory(_:))
        }
        item.toolTip = item.label
        return item
    }

    @objc private func toolbarPressed(_ sender: NSToolbarItem) {
        if let action = HistoryAction(rawValue: sender.itemIdentifier.rawValue) { perform(action) }
    }

    func validateToolbarItem(_ item: NSToolbarItem) -> Bool {
        guard let action = HistoryAction(rawValue: item.itemIdentifier.rawValue) else { return !shown.isEmpty }
        return selection.map(action.isAvailable(for:)) ?? false
    }

    // MARK: Grid

    func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int { shown.count }

    func collectionView(_ collectionView: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
        let item = collectionView.makeItem(withIdentifier: HistoryItem.identifier, for: indexPath)
        guard let item = item as? HistoryItem, shown.indices.contains(indexPath.item) else { return item }
        let entry = shown[indexPath.item]
        item.show(entry, picture: pictures[entry.id])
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
        let version = versions[id, default: 0], url = history.fileURL(for: id)
        let longest = max(ChromeDrawing.historyTileSize.width, ChromeDrawing.historyTileSize.height) * (window?.backingScaleFactor ?? 2)
        let image = await Task.detached(priority: .userInitiated) { () -> CGImage? in
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
            return CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: longest,
            ] as CFDictionary)
        }.value
        guard let image else { return nil }
        guard version == versions[id, default: 0] else { return await thumbnail(for: id) }
        let picture = NSImage(cgImage: image, size: entry.pointSize)
        if isOpen { pictures[id] = picture }
        return picture
    }
}
