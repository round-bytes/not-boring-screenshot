import AppKit
import Combine

/// What the editor needs from the rest of the app.
@MainActor
protocol EditorHost: AnyObject {
    func regularWindowDidOpen()
    func regularWindowDidClose()
    /// The capture's file now holds the flattened image.
    func editorDidFlatten(_ capture: Capture)
    func editorCopy(_ capture: Capture)
    func editorSave(_ capture: Capture, askingWhere: Bool) -> Capture?
    /// Everything was written, still editable, as the project at `url`.
    func editorDidSaveProject(at url: URL)
    /// Whether upload controls exist (see `AppEnvironment.isCloudAvailable`).
    var isCloudAvailable: Bool { get }
    func editorUpload(_ capture: Capture)
    func editorPin(_ capture: Capture)
    /// A readably named temporary copy for dragging, and its clean-up.
    func editorDragCopy(_ capture: Capture) -> URL?
    func editorDragEnded(_ capture: Capture, succeeded: Bool)
    func showError(_ message: String)
}

extension EditorHost {
    func editorDidSaveProject(at url: URL) {}
}

/// The annotation editor: a window whose title bar holds the top bar (panel
/// buttons, the tool strip, the chosen tool's options, Save As and Done),
/// the canvas, and the bottom bar (zoom, Drag Me, Share, Pin, Copy).
@MainActor
final class EditorWindowController: NSWindowController, NSWindowDelegate, EditorTopBarDelegate, EditorBottomBarDelegate,
    CropControlsDelegate, CanvasViewDelegate, BackgroundPanelDelegate, NSMenuItemValidation, NSSharingServicePickerDelegate {
    /// Called with the capture whose file now holds the flattened image.
    var onDone: ((Capture) -> Void)?
    /// Called once the window has closed, for whoever keeps the controller.
    var onClose: (() -> Void)?

    private(set) var capture: Capture
    let editor: Editor
    let decoded: ImageCodec.Decoded
    let canvas: CanvasView
    private weak var host: EditorHost?
    private var textEditing: TextEditingController?
    private var isExporting = false
    /// What is drawn, as it was when the window opened or its picture was
    /// last written: closing asks only when something changed since.
    private var written = ""
    /// Asks what to do with the changes on closing; tests replace it.
    var askToSave: (NSWindow, @escaping (SaveAnswer) -> Void) -> Void = SaveQuestion.ask
    private var isAsking = false
    /// The editor's shortcuts (Settings → Shortcuts).
    let shortcuts: LocalShortcutStore
    private var shortcutObserver: AnyCancellable?
    /// Where Copy Object puts an annotation and Paste reads one.
    var pasteboard: NSPasteboard = .general
    /// The private pasteboard type of one copied annotation.
    static let annotationType = NSPasteboard.PasteboardType("com.roundbytes.notboringscreenshot.annotation")
    /// Finds the text for the highlighter; tests replace it.
    var textLineFinder: TextLineFinding = VisionTextLineFinder()
    private(set) var textLineSearch: Task<Void, Never>?
    /// Runs the print panel; tests replace it.
    var runPrint: (NSPrintOperation) -> Void = { operation in
        if ScreenPresence.isEnabled { operation.run() }
    }

    /// The bar in the title bar: tools, their options, Save As and Done.
    let topBar = EditorTopBar()
    private var topBarHeight: NSLayoutConstraint?
    /// Settings › Annotate › Show color names, as last handed over.
    private var showsColorNames = false
    /// The current colour's name (Settings › Annotate › Show color names).
    var colorNameLabel: NSTextField { topBar.colorPill.nameLabel }

    /// Zoom, Drag Me and the export actions.
    let bottomBar = EditorBottomBar()
    /// Share, Pin, Copy, and Upload with cloud.
    var actionButtons: [PillButton] { bottomBar.actionButtons }
    /// Shows the sharing services; tests replace it.
    var presentSharing: (NSSharingServicePicker, NSView) -> Void = { picker, view in
        ScreenPresence.show(picker, from: view)
    }
    /// What the top bar shows now.
    private(set) var chromeState: EditorChromeState?
    /// "Custom Ratio…" was chosen: the crop fields hold the ratio's terms.
    private var cropRatioIsCustom = false
    /// The Image size sheet while it is open.
    private(set) var imageSizeSheet: ImageSizeSheet?

    /// The Background panel, on the left of the canvas while open.
    let backgroundPanel = BackgroundPanel()
    /// Open with the Background button or B; hidden, not closed, while
    /// cropping.
    private(set) var isBackgroundPanelOpen = false
    private var canvasLeading: (toContent: NSLayoutConstraint, toPanel: NSLayoutConstraint)?
    /// Presets, added images and the background last used, shared by every
    /// editor.
    let backgroundStore: BackgroundStore
    /// The desktop picture for the Wallpapers section.
    private let wallpaper: WallpaperProviding?
    /// Asks for a preset's name, nil when cancelled; tests replace it.
    var askPresetName: ((@escaping (String?) -> Void) -> Void)?
    /// Chooses an image file to add to the Wallpapers; tests replace it.
    var chooseBackgroundImage: ((@escaping (URL?) -> Void) -> Void)?
    /// Says why something was refused; tests replace it.
    var showMessage: ((String) -> Void)?
    /// This session's captures, oldest first, for the Add Screenshot menu.
    var sessionCaptures: () -> [Capture] = { [] }
    /// Chooses an image file to add as a screenshot; tests replace it.
    var chooseScreenshotFile: ((@escaping (URL?) -> Void) -> Void)?
    /// Shows the Add Screenshot menu below a view; tests replace it.
    var presentAddScreenshotMenu: (NSMenu, NSView) -> Void = { menu, view in ScreenPresence.popUp(menu, below: view) }
    /// Where each added image's pixels were read: read again from there
    /// when an undo brings back one the session let go.
    private(set) var addedImageSources: [String: URL] = [:]
    /// The project file this window came from or was last saved as: Save
    /// writes there.
    private(set) var projectURL: URL?
    /// Added images whose pixels could not be read again, not retried.
    private var unreadableAddedImages: Set<String> = []
    /// A slider drag or the colour panel is changing the background: the
    /// changes until it ends are one undo step.
    private(set) var isAdjustingBackground = false
    private var blurredSwatches: (key: [AnyHashable], images: [NSImage])?
    private var thumbnails: [String: NSImage] = [:]
    /// Image ids whose pixels could not be read again, not retried.
    private var unreadableImages: Set<String> = []
    private var colorPanelObserver: NSObjectProtocol?
    /// The id of the desktop picture as an image fill.
    static let desktopImageID = "desktop"
    /// Each drawing tool's options as last used in this window; choosing the
    /// tool again gives them back.
    private var toolStyles: [Tool: FfiStyle] = [:]
    /// The options last chosen, kept here when there are no settings.
    private var ownStyleDefaults: EditorStyleDefaults?

    static let minimumSize = NSSize(width: 640, height: 480)

    /// Where the window's frame is remembered between editors.
    private let settings: AppSettings?
    /// The sessions of every capture edited so far, this one's included.
    private let registry: EditorRegistry
    /// True once the window is on screen: from then on a move or resize is
    /// the user's and is remembered. The placement before is not.
    private var tracksFrame = false
    private var settingsObservers: Set<AnyCancellable> = []
    /// True while this editor keeps the Dock icon shown (Settings ›
    /// Annotate › Show Dock icon).
    private(set) var countsForDockIcon = false

    /// Throws when the capture's image cannot be read or the core rejects it.
    /// `newestOpenEditor` is the frame of the newest editor still open, so
    /// this one opens offset from it; `screens` replaces the real screens'
    /// visible frames (the pointer's first) in tests.
    init(capture: Capture, registry: EditorRegistry, host: EditorHost?, shortcuts: LocalShortcutStore? = nil,
         settings: AppSettings? = nil, newestOpenEditor: NSRect? = nil, screens: [NSRect]? = nil,
         backgrounds: BackgroundStore? = nil, wallpaper: WallpaperProviding? = nil) throws {
        let isNewSession = !registry.contains(id: capture.id)
        let session = try registry.session(for: capture)
        // A new session starts from the options last used in any editor; one
        // reopened keeps its own.
        if isNewSession, let stored = settings?.editorStyleDefaults {
            _ = session.editor.setStyle(style: stored.applied(to: session.editor.style()))
        }
        self.capture = capture
        self.registry = registry
        editor = session.editor
        decoded = session.decoded
        canvas = CanvasView(editor: session.editor, decoded: session.decoded)
        self.host = host
        self.shortcuts = shortcuts ?? LocalShortcutStore(isCloudAvailable: host?.isCloudAvailable ?? false)
        self.settings = settings
        backgroundStore = backgrounds ?? BackgroundStore(directory: nil, settings: settings)
        self.wallpaper = wallpaper

        // The content runs under the title bar, which holds the top bar; an
        // empty unified toolbar gives the tall title bar with the traffic
        // lights centred in it.
        let window = EditorWindow(contentRect: NSRect(origin: .zero, size: Self.minimumSize),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                                  backing: .buffered, defer: false)
        window.title = String(localized: .editorAnnotate)
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.minSize = Self.minimumSize
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        window.collectionBehavior.insert(.fullScreenPrimary)
        super.init(window: window)
        window.delegate = self
        window.shortcutHandler = { [weak self] event in self?.handleShortcut(event) ?? false }
        shortcutObserver = self.shortcuts.didChange.sink { [weak self] in self?.updateToolTips() }
        topBar.delegate = self
        topBar.favorites = settings
        topBar.cropDelegate = self
        showsColorNames = settings?.showColorNames ?? false
        canvas.delegate = self
        canvas.shouldInterceptPointer = { [weak self] in
            self?.endBackgroundAdjust()
            return self?.finishTextEditing() ?? false
        }
        buildContent(in: window)
        // Placed once the toolbar is attached. The content fills the whole
        // frame, title bar included, so there is no chrome to add.
        let content = window.contentView?.frame.size ?? Self.minimumSize
        let chrome = NSSize(width: window.frame.width - content.width, height: window.frame.height - content.height)
        let placement = EditorWindowPlacement(screens: screens ?? EditorWindowPlacement.currentScreens(),
                                              stored: settings?.editorWindowFrame, newestOpenEditor: newestOpenEditor)
        window.setFrame(placement.frame(chrome: chrome, minimum: Self.minimumSize), display: false)
        fitTopBarToTitleBar()
        observeSettings()
        refreshControls()
        updateToolTips()
        // The capture is placed in the window's final size.
        window.contentView?.layoutSubtreeIfNeeded()
        // Settings › Annotate › Background tool: Remember if tool was opened.
        if settings?.backgroundRememberOpen == true, settings?.backgroundPanelWasOpen == true {
            openBackgroundPanel()
            window.contentView?.layoutSubtreeIfNeeded()
        }
        canvas.showOpening()
        written = editor.documentJson()
    }

    /// Makes the top bar as tall as the title bar, so the traffic lights sit
    /// centred beside its controls.
    private func fitTopBarToTitleBar() {
        guard let window else { return }
        window.layoutIfNeeded()
        topBarHeight?.constant = EditorTopBar.height(fittingTrafficLightsOf: window)
        topBar.needsLayout = true
    }

    /// Settings › Annotate, applied now and whenever one changes while the
    /// editor is open. (`@Published` hands over the new value before it is
    /// stored, so each sink uses the values it is given.)
    private func observeSettings() {
        guard let settings else { return }
        settings.$shadowOnObjects.combineLatest(settings.$smoothDrawing, settings.$inverseArrowDirection)
            .sink { [weak self] shadow, smooth, inverse in
                guard let self else { return }
                self.editor.setRenderOptions(options: FfiRenderOptions(objectShadow: shadow, smoothPencil: smooth))
                self.editor.setInverseArrows(on: inverse)
                self.canvas.refresh()
            }
            .store(in: &settingsObservers)
        settings.$showColorNames
            .sink { [weak self] on in
                self?.showsColorNames = on
                self?.refreshControls()
            }
            .store(in: &settingsObservers)
        settings.$editorAlwaysOnTop
            .sink { [weak self] on in self?.window?.level = on ? .floating : .normal }
            .store(in: &settingsObservers)
        settings.$canvasAutoExpand
            .sink { [weak self] on in self?.editor.setAutoExpand(on: on) }
            .store(in: &settingsObservers)
        settings.$editorShowsDockIcon
            .dropFirst()
            .sink { [weak self] on in self?.dockIconSettingChanged(on) }
            .store(in: &settingsObservers)
    }

    private var showsDockIcon: Bool { settings?.editorShowsDockIcon ?? true }

    /// Turned on or off while the editor is open: the Dock icon follows at
    /// once.
    private func dockIconSettingChanged(_ on: Bool) {
        guard isOpen, on != countsForDockIcon else { return }
        countsForDockIcon = on
        if on { host?.regularWindowDidOpen() } else { host?.regularWindowDidClose() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    // MARK: Layout

    private func buildContent(in window: NSWindow) {
        let content = NSView()
        window.contentView = content
        canvas.translatesAutoresizingMaskIntoConstraints = false
        bottomBar.translatesAutoresizingMaskIntoConstraints = false
        topBar.translatesAutoresizingMaskIntoConstraints = false
        backgroundPanel.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(canvas)
        content.addSubview(backgroundPanel)
        content.addSubview(bottomBar)
        content.addSubview(topBar)
        let barHeight = topBar.heightAnchor.constraint(equalToConstant: EditorTopBar.defaultHeight)
        topBarHeight = barHeight
        let toContent = canvas.leadingAnchor.constraint(equalTo: content.leadingAnchor)
        canvasLeading = (toContent, canvas.leadingAnchor.constraint(equalTo: backgroundPanel.trailingAnchor))
        backgroundPanel.isHidden = true
        backgroundPanel.delegate = self
        NSLayoutConstraint.activate([
            backgroundPanel.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            backgroundPanel.widthAnchor.constraint(equalToConstant: ChromeDrawing.backgroundPanelWidth),
            backgroundPanel.topAnchor.constraint(equalTo: topBar.bottomAnchor),
            backgroundPanel.bottomAnchor.constraint(equalTo: bottomBar.topAnchor),
            toContent,
            topBar.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            topBar.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            topBar.topAnchor.constraint(equalTo: content.topAnchor),
            barHeight,
            canvas.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            canvas.topAnchor.constraint(equalTo: topBar.bottomAnchor),
            canvas.bottomAnchor.constraint(equalTo: bottomBar.topAnchor),
            bottomBar.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            bottomBar.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            bottomBar.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            bottomBar.heightAnchor.constraint(equalToConstant: EditorBottomBar.height),
        ])
        bottomBar.delegate = self
        bottomBar.cropDelegate = self
        bottomBar.update(zoomPercent: 100, showsUpload: host?.isCloudAvailable == true)
        bottomBar.dragPill.body.fileForDrag = { [weak self] in self?.prepareDrag() }
        bottomBar.dragPill.body.dragEnded = { [weak self] operation in
            guard let self else { return }
            self.host?.editorDragEnded(self.capture, succeeded: !operation.isEmpty)
        }

        // Empty: only for the title bar's height. The controls are the top
        // bar's, in the content.
        let toolbar = NSToolbar(identifier: "editor")
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = false
        window.toolbar = toolbar
        window.toolbarStyle = .unified
    }

    // MARK: Top bar

    /// "Arrow (A)", with the key the user gave the tool; the same for the
    /// bottom bar's actions.
    private func updateToolTips() {
        func tip(_ name: String, _ command: EditorCommand) -> String {
            shortcuts.shortcut(for: command).map { "\(name) (\($0.displayString))" } ?? name
        }
        for info in EditorTools.all {
            topBar.setToolTip(tip(info.name, info.command), for: info.tool)
        }
        topBar.panelButtons[.background]?.body.toolTip = tip(String(localized: .backgroundTitle), .backgroundTool)
        topBar.panelButtons[.addScreenshot]?.body.toolTip = tip(String(localized: .editorAddScreenshot), .addScreenshot)
        bottomBar.pinButton.body.toolTip = tip(String(localized: .commonPinToScreen), .pin)
        bottomBar.copyButton.body.toolTip = tip(String(localized: .commonCopy), .copyScreenshot)
        bottomBar.uploadButton.body.toolTip = tip(String(localized: .commonUpload), .upload)
    }

    /// The tooltip of a tool's segment, or of the Crop button (tests).
    func toolTip(for tool: Tool) -> String? {
        topBar.toolTip(for: tool)
    }

    func topBarChoseTool(_ tool: Tool) {
        choose(tool)
        returnKeyboardToCanvas()
    }

    /// Picks a tool from the strip or with its key. A drawing tool comes back
    /// with the options it last had in this window, or, the first time, the
    /// options last used; the selection is let go rather than restyled.
    private func choose(_ tool: Tool) {
        finishTextEditing()
        endBackgroundAdjust()
        let previous = editor.tool()
        let restored = toolStyles[tool] ?? lastStyleDefaults?.applied(to: editor.style())
        canvas.handle(editor.setTool(tool: tool))
        if tool == .highlighter { findTextLines() }
        if tool != previous, Self.remembersOptions(tool) {
            canvas.handle(editor.clearSelection())
            if let restored { canvas.handle(editor.setStyle(style: restored)) }
            // What it starts with is what it comes back with, until the user
            // changes an option. A look adopted from a pasted annotation or
            // a text opened for editing does not count.
            toolStyles[tool] = editor.style()
        }
        refreshControls()
    }

    /// The highlighter takes the height of the text it runs along. The text
    /// is looked for once, when the tool is first picked.
    private func findTextLines() {
        guard textLineSearch == nil,
              let image = ImageCodec.makeImage(rgba: decoded.rgba, width: decoded.width, height: decoded.height,
                                               colorSpace: decoded.colorSpace) else { return }
        textLineSearch = Task { [weak self, textLineFinder] in
            let lines = await textLineFinder.lines(in: image)
            self?.editor.setTextLines(lines: lines.map {
                FfiRect(x: Float($0.minX), y: Float($0.minY), w: Float($0.width), h: Float($0.height))
            })
        }
    }

    /// The tools whose options are remembered: all but Move and Crop.
    private static func remembersOptions(_ tool: Tool) -> Bool {
        tool != .select && tool != .crop
    }

    /// The options last chosen in any editor (Settings), or in this one.
    private var lastStyleDefaults: EditorStyleDefaults? {
        settings?.editorStyleDefaults ?? ownStyleDefaults
    }

    /// After the user changed an option (a pill or a size key): the tool
    /// that draws the selection, or with nothing selected the tool in use,
    /// keeps it, and the five lasting options are stored for new editors.
    private func optionsChanged() {
        let style = editor.style()
        let owner = editor.selection() == nil ? editor.tool() : editor.selectionTool()
        if let owner, Self.remembersOptions(owner) { toolStyles[owner] = style }
        let lasting = EditorStyleDefaults(style)
        ownStyleDefaults = lasting
        if let settings, settings.editorStyleDefaults != lasting { settings.editorStyleDefaults = lasting }
    }

    func topBarTogglePanel(_ panel: EditorPanel) {
        switch panel {
        case .crop: break
        case .background:
            toggleBackgroundPanel()
            return
        case .addScreenshot:
            // Crop mode shows the capture alone; its bar has no such button.
            if editor.tool() != .crop { showAddScreenshotMenu() }
            return
        }
        finishTextEditing()
        endBackgroundAdjust()
        if editor.tool() == .crop {
            canvas.handle(editor.cancelCrop())
            canvas.handle(editor.setTool(tool: .select))
        } else {
            canvas.handle(editor.setTool(tool: .crop))
        }
        refreshControls()
        returnKeyboardToCanvas()
    }

    func topBarChanged(_ change: StyleChange) {
        switch change {
        case .color(let color): updateStyle { $0.color = color }
        case .strokeWidth(let width): updateStyle { $0.strokeWidth = width }
        case .fontSize(let size): updateStyle { $0.fontSize = size }
        case .textStyle(let style): updateStyle { $0.textStyle = style }
        case .arrowStyle(let style): updateStyle { $0.arrowStyle = style }
        case .counterStyle(let style): updateStyle { $0.counterStyle = style }
        case .redactionStrength(let strength): updateStyle { $0.effectStrength = strength }
        case .nextNumber(let number):
            editor.setNextCounterNumber(number: number)
            refreshControls()
            // The number is typed or stepped in the open menu, which has the keyboard.
            return
        case .drawsOver(let on):
            editor.setDrawsOver(on: on)
            refreshControls()
        case .redactionStyle(let style):
            // Sets what the Redaction tool draws and converts a selected redaction.
            canvas.handle(editor.setRedactionStyle(style: style))
            refreshControls()
        case .spotlightForm(let form):
            canvas.handle(editor.setSpotlightForm(form: form))
            refreshControls()
        case .spotlightStrength(let strength):
            canvas.handle(editor.setSpotlightStrength(strength: strength))
            refreshControls()
        }
        returnKeyboardToCanvas()
    }

    func topBarSaveAs() { saveCaptureAs(nil) }

    func topBarDone() { done(nil) }

    /// After a click in the bar the keys go back to the canvas (tool keys,
    /// Delete), unless text is being typed.
    private func returnKeyboardToCanvas() {
        guard let window, textEditing?.isActive != true, window.firstResponder !== canvas else { return }
        window.makeFirstResponder(canvas)
    }

    // MARK: Bottom bar

    func bottomBarZoom(_ choice: ZoomChoice) {
        switch choice {
        case .fit: canvas.fitToWindow()
        case .percent(let percent): canvas.zoom(toPercent: percent)
        case .zoomIn: canvas.zoomIn(nil)
        case .zoomOut: canvas.zoomOut(nil)
        }
        returnKeyboardToCanvas()
    }

    /// The system's sharing services for a flattened, readably named copy.
    func bottomBarShare(from view: NSView) {
        guard let url = prepareDrag() else { return }
        let picker = NSSharingServicePicker(items: [url])
        picker.delegate = self
        presentSharing(picker, view)
    }

    nonisolated func sharingServicePicker(_ picker: NSSharingServicePicker, didChoose service: NSSharingService?) {
        // The copy is cleaned up like a drag's: at once when nothing was
        // chosen, a while later when a service has it.
        MainActor.assumeIsolated {
            host?.editorDragEnded(capture, succeeded: service != nil)
        }
    }

    func bottomBarPin() { pinCapture(nil) }

    func bottomBarCopy() { copyCapture(nil) }

    func bottomBarUpload() { uploadCapture(nil) }

    // MARK: Crop mode

    func cropChoseAspect(_ choice: CropAspectChoice) {
        let draft = editor.cropDraft()
        cropRatioIsCustom = choice == .custom
        let aspect: CropAspect
        switch choice {
        case .freeform: aspect = .freeform
        case .original: aspect = .original
        case .ratio(let w, let h): aspect = .ratio(w: w, h: h)
        case .custom:
            // The frame's own shape, in lowest terms, to start from.
            let (w, h) = Self.lowestTerms(Self.pixels(draft?.w), Self.pixels(draft?.h))
            aspect = .ratio(w: min(w, Self.maxRatioTerm), h: min(h, Self.maxRatioTerm))
        }
        canvas.handle(editor.setCropAspect(aspect: aspect))
        refreshControls()
        returnKeyboardToCanvas()
    }

    func cropTyped(_ value: UInt32, in field: CropField) {
        guard let crop = chromeState?.crop, let draft = editor.cropDraft() else { return }
        if crop.isCustom {
            let term = min(value, Self.maxRatioTerm)
            let (w, h) = field == .width ? (term, crop.height) : (crop.width, term)
            canvas.handle(editor.setCropAspect(aspect: .ratio(w: w, h: h)))
        } else {
            let (w, h) = (Self.pixels(draft.w), Self.pixels(draft.h))
            canvas.handle(field == .width ? editor.setCropSize(width: value, height: h) : editor.setCropSize(width: w, height: value))
        }
        refreshControls()
    }

    /// Exchanges the fields: the frame's width and height in Freeform, the
    /// ratio's terms otherwise.
    func cropSwap() {
        guard let draft = editor.cropDraft() else { return }
        switch editor.cropAspect() {
        case .freeform:
            canvas.handle(editor.setCropSize(width: Self.pixels(draft.h), height: Self.pixels(draft.w)))
        case .original:
            // The capture as it is turned now, not as it was decoded.
            let capture = editor.stageGeometry().capture
            let (w, h) = Self.lowestTerms(Self.pixels(capture.w), Self.pixels(capture.h))
            canvas.handle(editor.setCropAspect(aspect: .ratio(w: min(h, Self.maxRatioTerm), h: min(w, Self.maxRatioTerm))))
        case .ratio(let w, let h):
            canvas.handle(editor.setCropAspect(aspect: .ratio(w: h, h: w)))
        }
        refreshControls()
        returnKeyboardToCanvas()
    }

    func cropCancel() {
        canvas.handle(editor.cancelCrop())
        refreshControls()
        returnKeyboardToCanvas()
    }

    func cropApply() {
        canvas.handle(editor.applyCrop())
        refreshControls()
        returnKeyboardToCanvas()
    }

    func cropSetSnapping(_ on: Bool) {
        editor.setCropSnapping(on: on)
        refreshControls()
        returnKeyboardToCanvas()
    }

    func cropRevert() {
        canvas.handle(editor.revertToOriginal())
        refreshControls()
        returnKeyboardToCanvas()
    }

    func cropFieldsDone() {
        returnKeyboardToCanvas()
    }

    func cropSetFill(_ color: FfiColor) {
        canvas.handle(editor.setCanvasFill(color: color))
        refreshControls()
        returnKeyboardToCanvas()
    }

    func cropRotate() {
        canvas.handle(editor.rotateLeft())
        refreshControls()
        returnKeyboardToCanvas()
    }

    func cropFlip(vertical: Bool) {
        canvas.handle(editor.flip(vertical: vertical))
        refreshControls()
        returnKeyboardToCanvas()
    }

    func cropSetImageScale(_ scale: Float) {
        canvas.handle(editor.setOutputScale(scale: scale))
        refreshControls()
        returnKeyboardToCanvas()
    }

    /// The sheet for a size of one's own, on the frame as exported.
    func cropCustomImageSize() {
        guard imageSizeSheet == nil else { return }
        let frame = editor.stageGeometry().frame
        let sheet = ImageSizeSheet(fullWidth: Self.pixels(frame.w), fullHeight: Self.pixels(frame.h),
                                   scale: editor.stage().outputScale)
        sheet.onSet = { [weak self] scale in self?.cropSetImageScale(scale) }
        sheet.onEnd = { [weak self] in self?.imageSizeSheet = nil }
        imageSizeSheet = sheet
        if let window { ScreenPresence.beginSheet(sheet.window, for: window) }
    }

    /// The core's largest ratio term (`MAX_RATIO_TERM`).
    static let maxRatioTerm: UInt32 = 10_000

    /// A frame side as a whole number of pixels, at least 1.
    static func pixels(_ value: Float?) -> UInt32 {
        guard let value, value.isFinite, value >= 1 else { return 1 }
        return value >= Float(UInt32.max) ? UInt32.max : UInt32(value.rounded())
    }

    static func lowestTerms(_ w: UInt32, _ h: UInt32) -> (UInt32, UInt32) {
        var (a, b) = (max(w, 1), max(h, 1))
        while b != 0 { (a, b) = (b, a % b) }
        return (max(w, 1) / a, max(h, 1) / a)
    }

    // MARK: Shortcuts

    /// True while text has the keyboard: an annotation being typed or any
    /// text field.
    var isTyping: Bool {
        if textEditing?.isActive == true { return true }
        return window?.firstResponder is NSText
    }

    /// Runs the editor command `event` types, if any. Keys that belong to
    /// text being edited are left to it.
    func handleShortcut(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown, !isExporting,
              let command = EditorShortcutRouter.command(for: event, in: shortcuts, isTyping: isTyping) else { return false }
        endBackgroundAdjust()
        return perform(command)
    }

    /// Runs one command. False when it does not apply now (the key then
    /// goes on as usual).
    @discardableResult
    func perform(_ command: EditorCommand) -> Bool {
        if let tool = command.tool {
            choose(tool)
            return true
        }
        switch command {
        case .copyObject: copyObject()
        case .duplicateObject:
            guard editor.selection() != nil else { return false }
            canvas.handle(editor.duplicateSelection())
            refreshControls()
        case .save: saveCapture(nil)
        case .saveAs: saveCaptureAs(nil)
        case .copyScreenshot: copyCapture(nil)
        case .upload:
            guard host?.isCloudAvailable == true else { return false }
            uploadCapture(nil)
        case .print: printCapture(nil)
        case .pin: pinCapture(nil)
        case .increaseToolSize: stepToolSize(up: true)
        case .decreaseToolSize: stepToolSize(up: false)
        case .backgroundTool:
            // Crop mode shows the capture alone; its bar has no Background button.
            guard editor.tool() != .crop else { return false }
            toggleBackgroundPanel()
        case .addScreenshot:
            guard editor.tool() != .crop else { return false }
            showAddScreenshotMenu()
        case .addScreenshotFile:
            guard editor.tool() != .crop else { return false }
            finishTextEditing()
            endBackgroundAdjust()
            addScreenshotFromFile(nil)
        default: return false
        }
        return true
    }

    /// Small, Medium, Large for the tool or the selected annotation; the
    /// core clamps at both ends.
    private func stepToolSize(up: Bool) {
        canvas.handle(editor.stepToolSize(up: up))
        optionsChanged()
        refreshControls()
    }

    /// The selected annotation onto the pasteboard, to paste into this or
    /// another editor; with nothing selected, the annotated image.
    private func copyObject() {
        guard let json = editor.copySelection() else {
            copyCapture(nil)
            return
        }
        pasteboard.clearContents()
        let item = NSPasteboardItem()
        item.setString(json, forType: Self.annotationType)
        pasteboard.writeObjects([item])
    }

    /// Paste: an annotation copied with Copy Object.
    @objc func paste(_ sender: Any?) {
        guard !isExporting, let json = pasteboard.string(forType: Self.annotationType) else { return }
        finishTextEditing()
        canvas.handle(editor.paste(json: json))
        refreshControls()
    }

    /// The annotated image, scaled to fit the page.
    @objc func printCapture(_ sender: Any?) {
        flatten { [weak self] capture in
            guard let self, let image = NSImage(contentsOf: capture.fileURL) else { return }
            image.size = capture.pointSize
            let info = NSPrintInfo.shared.copy() as? NSPrintInfo ?? NSPrintInfo()
            info.horizontalPagination = .fit
            info.verticalPagination = .fit
            info.isHorizontallyCentered = true
            info.isVerticallyCentered = true
            let view = NSImageView(frame: NSRect(origin: .zero, size: capture.pointSize))
            view.image = image
            view.imageScaling = .scaleProportionallyUpOrDown
            let operation = NSPrintOperation(view: view, printInfo: info)
            operation.jobTitle = self.capture.savedName ?? String(localized: .editorScreenshot)
            self.runPrint(operation)
        }
    }

    // MARK: Control actions

    private func updateStyle(_ change: (inout FfiStyle) -> Void) {
        var style = editor.style()
        change(&style)
        canvas.handle(editor.setStyle(style: style))
        optionsChanged()
        refreshControls()
    }

    /// Makes every control show the session's tool and style.
    private func refreshControls() {
        let tool = editor.tool()
        let selectedKind = editor.selection() == nil ? nil : editor.selectedShapeKind()
        // A selected redaction shows its own style.
        let redaction = EditorTools.redactionStyles.first { $0.kind == selectedKind }?.style ?? editor.redactionStyle()
        let editingText = textEditing?.isActive == true
        let state = EditorChromeState(tool: tool, style: editor.style(),
                                      options: ToolOptions.options(for: editor.optionsTool(), redaction: redaction),
                                      redaction: redaction, spotlightForm: editor.spotlightForm(),
                                      spotlightStrength: editor.spotlightStrength(),
                                      nextNumber: editor.nextCounterNumber(), drawsOver: editor.drawsOver(),
                                      litPanels: Self.litPanels(tool: tool, backgroundOpen: isBackgroundPanelOpen),
                                      availablePanels: Self.availablePanels(tool: tool),
                                      colorNames: showsColorNames, canFinish: !isExporting && !editingText,
                                      crop: cropState())
        if state != chromeState {
            chromeState = state
            topBar.update(state)
            bottomBar.update(crop: state.crop)
        }

        bottomBar.isEnabled = !isExporting
        resupplyBackgroundImage()
        resupplyAddedImages()
        updateBackgroundPanel(tool: tool)
        // Crop mode ended (Cancel, Crop, Esc, a tool key, Undo) with a size
        // field still holding the keyboard: hand it back to the canvas.
        if state.crop == nil, topBar.isEditingCropField { returnKeyboardToCanvas() }
    }

    /// What the crop bars show; nil outside crop mode.
    private func cropState() -> CropChromeState? {
        let aspect = editor.cropAspect()
        guard editor.tool() == .crop, let draft = editor.cropDraft() else {
            cropRatioIsCustom = false
            return nil
        }
        var (width, height) = (Self.pixels(draft.w), Self.pixels(draft.h))
        if case .ratio(let w, let h) = aspect, cropRatioIsCustom {
            (width, height) = (w, h)
        } else {
            cropRatioIsCustom = false
        }
        let stage = editor.stage()
        let size = editor.finalSize()
        return CropChromeState(aspect: aspect, isCustom: cropRatioIsCustom, width: width, height: height,
                               snapping: editor.cropSnapping(), canRevert: editor.isModifiedFromOriginal(),
                               fill: stage.canvasFill, finalWidth: size.width, finalHeight: size.height,
                               outputScale: stage.outputScale)
    }

    /// The panel buttons on show: Crop, Add Screenshot and Background;
    /// while cropping only Crop, the way out.
    static func availablePanels(tool: Tool) -> Set<EditorPanel> {
        tool == .crop ? [.crop] : [.crop, .addScreenshot, .background]
    }

    static func litPanels(tool: Tool, backgroundOpen: Bool) -> Set<EditorPanel> {
        if tool == .crop { return [.crop] }
        return backgroundOpen ? [.background] : []
    }

    /// The Redaction style the bar shows (tests).
    var shownRedactionStyle: RedactionStyle? { chromeState?.redaction }

    /// Picks a Redaction style as its menu item does (tests).
    func chooseRedactionStyle(_ style: RedactionStyle) {
        topBarChanged(.redactionStyle(style))
    }

    // MARK: CanvasViewDelegate

    /// Each dropped picture becomes an image object where it was let go,
    /// those after the first a little further down and right.
    func canvas(_ canvas: CanvasView, dropped pictures: [URL], at point: FfiPoint) {
        for (i, url) in pictures.prefix(AddScreenshot.maxImages).enumerated() {
            let step = Float(i) * 24 * Float(decoded.scale)
            addImage(id: "file-" + UUID().uuidString, url: url, scale: nil, at: FfiPoint(x: point.x + step, y: point.y + step))
        }
    }

    func canvasDidChange(_ canvas: CanvasView) {
        refreshControls()
    }

    func canvas(_ canvas: CanvasView, beginTextEdit request: TextEditRequest) {
        finishTextEditing()
        textEditing = TextEditingController(canvas: canvas, request: request) { [weak self] event in
            guard let self else { return }
            self.textEditing = nil
            self.canvas.handle(event)
            self.refreshControls()
        }
        refreshControls()
    }

    func canvasViewportDidChange(_ canvas: CanvasView) {
        textEditing?.reposition()
        bottomBar.update(zoomPercent: canvas.zoomPercent, showsUpload: host?.isCloudAvailable == true)
    }

    func canvas(_ canvas: CanvasView, handleShortcut event: NSEvent) -> Bool {
        handleShortcut(event)
    }

    /// Commits an in-place text edit. True when one was open.
    @discardableResult
    private func finishTextEditing() -> Bool {
        guard let editing = textEditing, editing.isActive else { return false }
        editing.commit()
        return true
    }

    // MARK: Background panel

    func toggleBackgroundPanel() {
        finishTextEditing()
        if isBackgroundPanelOpen {
            closeBackgroundPanel()
        } else {
            openBackgroundPanel()
        }
        returnKeyboardToCanvas()
    }

    /// Opens the panel. A capture with no background keeps none until one is
    /// chosen; that starts from the settings used last.
    func openBackgroundPanel() {
        guard !isBackgroundPanelOpen, editor.tool() != .crop else { return }
        isBackgroundPanelOpen = true
        settings?.backgroundPanelWasOpen = true
        backgroundPanel.lastBackground = backgroundStore.lastUsed ?? defaultBackground()
        refreshControls()
    }

    func closeBackgroundPanel() {
        guard isBackgroundPanelOpen else { return }
        endBackgroundAdjust()
        isBackgroundPanelOpen = false
        settings?.backgroundPanelWasOpen = false
        refreshControls()
    }

    /// Shows or hides the panel as its state and the tool say, and brings
    /// its contents up to date.
    private func updateBackgroundPanel(tool: Tool) {
        let shown = isBackgroundPanelOpen && tool != .crop
        if backgroundPanel.isHidden == shown, let canvasLeading {
            backgroundPanel.isHidden = !shown
            // The old one goes first: together they contradict each other.
            (shown ? canvasLeading.toContent : canvasLeading.toPanel).isActive = false
            (shown ? canvasLeading.toPanel : canvasLeading.toContent).isActive = true
            window?.contentView?.layoutSubtreeIfNeeded()
            // The canvas is narrower or wider: a view following Fit fits again.
            if canvas.followsFit { canvas.fitToWindow() }
        }
        guard shown else { return }
        let presets = backgroundStore.presets
        let background = editor.stage().background
        let wallpapers = backgroundWallpapers()
        let swatches = currentBlurredSwatches()
        let panel = backgroundPanel
        if panel.background != background || panel.presets != presets || panel.wallpapers != wallpapers
            || panel.blurredGrid.items.count != swatches.count || blurredSwatchesChanged {
            blurredSwatchesChanged = false
            panel.update(background, blurredSwatches: swatches, wallpapers: wallpapers, presets: presets)
        }
    }

    private var blurredSwatchesChanged = false

    /// The Blurred swatches from the capture, drawn again only when what
    /// they are made from changes (the canvas, a turn, a redaction).
    private func currentBlurredSwatches() -> [NSImage] {
        let stage = editor.stage()
        let key: [AnyHashable] = [stage.canvas.map { [$0.x, $0.y, $0.w, $0.h] } ?? [], stage.quarterTurns, stage.flipped,
                                  editor.baseMaskRects().map { [$0.x, $0.y, $0.w, $0.h] }]
        if let blurredSwatches, blurredSwatches.key == key { return blurredSwatches.images }
        let side = Int(ChromeDrawing.swatchSide * 2)
        let images = BackgroundPanel.tones.compactMap { tone -> NSImage? in
            var data = Data(count: side * side * 4)
            guard (try? editorRenderBlurredSwatch(editor: editor, tone: tone.tone, width: UInt32(side), height: UInt32(side),
                                                   out: &data)) != nil,
                  let image = ImageCodec.makeImage(rgba: data, width: side, height: side, colorSpace: decoded.colorSpace) else { return nil }
            return NSImage(cgImage: image, size: NSSize(width: side, height: side))
        }
        blurredSwatches = (key, images)
        blurredSwatchesChanged = true
        return images
    }

    /// The desktop picture of the window's screen, when it can be read,
    /// then every added image.
    private func backgroundWallpapers() -> [BackgroundWallpaper] {
        var list: [BackgroundWallpaper] = []
        if let url = desktopPictureURL(), let thumbnail = thumbnail(for: url) {
            list.append(BackgroundWallpaper(id: Self.desktopImageID, name: String(localized: .editorDesktopPicture), thumbnail: thumbnail, removable: false))
        }
        for url in backgroundStore.addedImages {
            guard let thumbnail = thumbnail(for: url) else { continue }
            list.append(BackgroundWallpaper(id: url.lastPathComponent, name: String(localized: .editorAddedImage), thumbnail: thumbnail, removable: true))
        }
        return list
    }

    private func desktopPictureURL() -> URL? {
        wallpaper?.desktopImageURL(for: window?.screen ?? NSScreen.main)
    }

    private func thumbnail(for url: URL) -> NSImage? {
        if let cached = thumbnails[url.path] { return cached }
        guard let image = BackgroundImageLoader.thumbnail(at: url, side: Int(ChromeDrawing.swatchSide * 2)) else { return nil }
        thumbnails[url.path] = image
        return image
    }

    /// Gives the session the pixels of image fill `id`; false when the
    /// picture cannot be read.
    @discardableResult
    private func supplyBackgroundImage(_ id: String) -> Bool {
        if editor.hasBackgroundImage(id: id) { return true }
        let url = id == Self.desktopImageID ? desktopPictureURL() : backgroundStore.url(forImage: id)
        guard let url, let pixels = BackgroundImageLoader.pixels(at: url, maxSide: BackgroundStore.maxImageSide,
                                                                 space: decoded.colorSpace) else { return false }
        do {
            try editor.setBackgroundImage(id: id, rgba: pixels.data, width: UInt32(pixels.width), height: UInt32(pixels.height))
        } catch {
            return false
        }
        return true
    }

    /// After an undo, a redo or a reopen the document may name an image
    /// the session let go: it is read again (once).
    private func resupplyBackgroundImage() {
        guard case .image(let id)? = editor.stage().background?.fill, !editor.hasBackgroundImage(id: id),
              !unreadableImages.contains(id) else { return }
        if supplyBackgroundImage(id) {
            canvas.refresh()
        } else {
            unreadableImages.insert(id)
        }
    }

    /// Applies `b` (nil: none) as one undo step; it becomes the one used
    /// last. An image fill whose picture is gone applies as transparent.
    private func applyBackground(_ b: FfiBackground?) {
        endBackgroundAdjust()
        var b = b
        if case .image(let id)? = b?.fill, !supplyBackgroundImage(id) { b?.fill = .transparent }
        canvas.handle(editor.setBackground(background: b))
        if b != nil, let applied = editor.stage().background { backgroundStore.lastUsed = applied }
        refreshControls()
    }

    /// Ends a slider drag or a run of colour panel changes: one undo step.
    private func endBackgroundAdjust() {
        guard isAdjustingBackground else { return }
        isAdjustingBackground = false
        editor.endBackgroundAdjust()
        if let applied = editor.stage().background { backgroundStore.lastUsed = applied }
        refreshControls()
    }

    private func beginBackgroundAdjust() {
        endBackgroundAdjust()
        editor.beginBackgroundAdjust()
        isAdjustingBackground = true
    }

    func backgroundPanelSet(_ b: FfiBackground?) {
        applyBackground(b)
        returnKeyboardToCanvas()
    }

    func backgroundPanelBeganAdjusting() {
        beginBackgroundAdjust()
    }

    func backgroundPanelAdjusted(_ b: FfiBackground) {
        if !isAdjustingBackground { beginBackgroundAdjust() }
        canvas.handle(editor.adjustBackground(background: b))
    }

    func backgroundPanelEndedAdjusting() {
        endBackgroundAdjust()
    }

    func backgroundPanelAddImage() {
        let add: (URL?) -> Void = { [weak self] url in
            guard let self, let url else { return }
            do {
                let stored = try self.backgroundStore.addImage(from: url)
                var b = self.editor.stage().background ?? self.backgroundStore.lastUsed ?? defaultBackground()
                b.fill = .image(id: stored.lastPathComponent)
                self.applyBackground(b)
            } catch {
                self.report(error.localizedDescription)
            }
        }
        if let chooseBackgroundImage { return chooseBackgroundImage(add) }
        guard let window else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .jpeg]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.prompt = String(localized: .commonAdd)
        ScreenPresence.beginSheet(panel, for: window) { response in add(response == .OK ? panel.url : nil) }
    }

    func backgroundPanelRemoveImage(id: String) {
        guard let url = backgroundStore.url(forImage: id) else { return }
        backgroundStore.removeImage(url)
        thumbnails[url.path] = nil
        refreshControls()
    }

    func backgroundPanelSavePreset() {
        endBackgroundAdjust()
        guard let background = editor.stage().background else { return }
        let save: (String?) -> Void = { [weak self] name in
            guard let self, let name else { return }
            do {
                try self.backgroundStore.savePreset(named: name, background)
            } catch {
                self.report(error.localizedDescription)
            }
            self.refreshControls()
        }
        if let askPresetName { return askPresetName(save) }
        guard let window else { return }
        let alert = NSAlert()
        alert.messageText = String(localized: .backgroundSavePreset)
        alert.informativeText = String(localized: .editorPresetDetail)
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 22))
        field.placeholderString = String(localized: .editorPresetName)
        alert.accessoryView = field
        alert.addButton(withTitle: String(localized: .commonSaveShort))
        alert.addButton(withTitle: String(localized: .commonCancel))
        alert.window.initialFirstResponder = field
        ScreenPresence.beginSheet(alert, for: window) { response in
            save(response == .alertFirstButtonReturn ? field.stringValue : nil)
        }
    }

    func backgroundPanelApplyPreset(_ preset: BackgroundPreset) {
        applyBackground(preset.background)
    }

    func backgroundPanelDeletePreset(_ preset: BackgroundPreset) {
        backgroundStore.deletePreset(preset.id)
        refreshControls()
    }

    func backgroundPanelPickColor() {
        let panel = NSColorPanel.shared
        panel.setTarget(self)
        panel.setAction(#selector(backgroundColorPanelChanged(_:)))
        if case .color(let color)? = editor.stage().background?.fill { panel.color = EditorPalette.color(color) }
        if colorPanelObserver == nil {
            // Closing the colour panel ends its run of changes.
            colorPanelObserver = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: panel,
                                                                        queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.endBackgroundAdjust() }
            }
        }
        ScreenPresence.showColorPanel()
    }

    /// A colour from the system panel: the changes until it closes, or
    /// anything else is done, are one undo step.
    @objc func backgroundColorPanelChanged(_ sender: NSColorPanel) {
        var b = editor.stage().background ?? backgroundStore.lastUsed ?? defaultBackground()
        b.fill = .color(color: EditorPalette.ffi(sender.color))
        backgroundPanelAdjusted(b)
    }

    private func report(_ message: String) {
        if let showMessage { return showMessage(message) }
        host?.showError(message)
    }

    // MARK: Add Screenshot

    /// The captures the Add Screenshot menu lists now.
    var addableCaptures: [Capture] { AddScreenshot.listed(sessionCaptures(), excluding: capture.id) }

    /// The session's other captures, newest first, then "From File…",
    /// below the Add Screenshot button.
    func showAddScreenshotMenu() {
        finishTextEditing()
        endBackgroundAdjust()
        let side = ChromeDrawing.menuThumbnailSide
        let scale = window?.backingScaleFactor ?? 2
        let menu = AddScreenshot.menu(for: addableCaptures,
                                      thumbnail: { AddScreenshot.thumbnail(at: $0.fileURL, side: side, scale: scale) },
                                      target: self, chooseCapture: #selector(addScreenshotFromMenu(_:)),
                                      chooseFile: #selector(addScreenshotFromFile(_:)))
        guard let anchor = topBar.panelButtons[.addScreenshot] else { return }
        presentAddScreenshotMenu(menu, anchor)
    }

    @objc func addScreenshotFromMenu(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID, let chosen = addableCaptures.first(where: { $0.id == id }) else { return }
        addScreenshot(chosen)
    }

    @objc func addScreenshotFromFile(_ sender: Any?) {
        let add: (URL?) -> Void = { [weak self] url in
            guard let self, let url else { return }
            self.addImage(id: "file-" + UUID().uuidString, url: url, scale: nil)
        }
        if let chooseScreenshotFile { return chooseScreenshotFile(add) }
        guard let window else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = AddScreenshot.fileTypes
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.prompt = String(localized: .commonAdd)
        ScreenPresence.beginSheet(panel, for: window) { response in add(response == .OK ? panel.url : nil) }
    }

    /// Adds another capture of this session as it looks now.
    func addScreenshot(_ other: Capture) {
        addImage(id: other.id.uuidString, url: other.fileURL, scale: other.scale, from: other)
    }

    /// Another capture's pixels as it looks now: its document rendered when
    /// it was opened in an editor, else its session file.
    private func pixels(of other: Capture) -> Result<AddedImageLoader.Pixels, AddedImageLoader.Failure> {
        if let session = registry.existing(id: other.id) {
            return AddedImageLoader.pixels(of: session, space: decoded.colorSpace, scale: other.scale)
        }
        return AddedImageLoader.pixels(at: other.fileURL, space: decoded.colorSpace, scale: other.scale)
    }

    /// Reads the image at `url` and places it right of the canvas, or centred
    /// on `point`, as one undo step; a refusal says why.
    private func addImage(id: String, url: URL, scale: CGFloat?, from other: Capture? = nil, at point: FfiPoint? = nil) {
        finishTextEditing()
        endBackgroundAdjust()
        guard editor.tool() != .crop else { return }
        let pixels: AddedImageLoader.Pixels
        switch other.map(pixels(of:)) ?? AddedImageLoader.pixels(at: url, space: decoded.colorSpace, scale: scale) {
        case .success(let read): pixels = read
        case .failure(.tooLarge): return report(Self.addedImageTooLarge)
        case .failure(.unreadable): return report(String(localized: .errorImageUnreadable(name: url.lastPathComponent)))
        }
        do {
            let (width, height, factor) = (UInt32(pixels.width), UInt32(pixels.height), Float(pixels.scale))
            let event = try point.map { try editor.addImageAt(id: id, rgba: pixels.data, width: width, height: height, scale: factor, at: $0) }
                ?? editor.addImage(id: id, rgba: pixels.data, width: width, height: height, scale: factor)
            // Changed pixels are held under another id.
            let held = editor.selectedImage() ?? id
            addedImageSources[held] = url
            unreadableAddedImages.remove(held)
            canvas.handle(event)
        } catch EditorError.TooManyImages {
            report(String(localized: .errorTooManyAddedImages(count: AddScreenshot.maxImages)))
        } catch EditorError.ImageTooLarge {
            report(Self.addedImageTooLarge)
        } catch EditorError.NoRoomForImage {
            report(String(localized: .errorNoRoomBesideCanvas))
        } catch {
            report(String(localized: .errorImageNotAdded(name: url.lastPathComponent)))
        }
        refreshControls()
        returnKeyboardToCanvas()
    }

    private static let addedImageTooLarge = String(localized: .errorAddedImageTooLarge(size: String(AddScreenshot.maxSide)))

    /// After an undo, a redo or a reopen the document may name an added
    /// image the session let go: it is read again from where it came from
    /// (once).
    private func resupplyAddedImages() {
        var changed = false
        for id in editor.missingImages() where !unreadableAddedImages.contains(id) {
            // An id may carry a counter after the capture's own.
            let other = sessionCaptures().last(where: { id.hasPrefix($0.id.uuidString) })
            let read = other.map(pixels(of:))
                ?? addedImageSources[id].map { AddedImageLoader.pixels(at: $0, space: decoded.colorSpace, scale: nil) }
            guard case .success(let pixels)? = read,
                  (try? editor.setImagePixels(id: id, rgba: pixels.data, width: UInt32(pixels.width),
                                              height: UInt32(pixels.height))) != nil else {
                unreadableAddedImages.insert(id)
                continue
            }
            changed = true
        }
        if changed { canvas.refresh() }
    }

    // MARK: Export

    /// Flattens off the main thread, with the canvas paused, then runs
    /// `then` with the updated capture.
    private func flatten(then: @escaping (Capture) -> Void) {
        guard !isExporting else { return }
        finishTextEditing()
        endBackgroundAdjust()
        isExporting = true
        canvas.isInteractionEnabled = false
        refreshControls()
        let editor = self.editor
        let decoded = self.decoded
        let url = capture.fileURL
        Task.detached(priority: .userInitiated) {
            let result = Result { try EditorExport.flatten(editor: editor, decoded: decoded, to: url) }
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.isExporting = false
                self.canvas.isInteractionEnabled = true
                self.refreshControls()
                switch result {
                case .success:
                    let flattened = self.flattenedCapture()
                    self.capture = flattened
                    self.written = self.editor.documentJson()
                    self.host?.editorDidFlatten(flattened)
                    then(flattened)
                case .failure(let error):
                    self.host?.showError(String(localized: .errorAnnotatedNotWritten(error: error.localizedDescription)))
                }
            }
        }
    }

    /// Flattens synchronously, for a drag that needs its file now.
    private func prepareDrag() -> URL? {
        guard !isExporting else { return nil }
        finishTextEditing()
        endBackgroundAdjust()
        do {
            try EditorExport.flatten(editor: editor, decoded: decoded, to: capture.fileURL)
        } catch {
            host?.showError(String(localized: .errorAnnotatedNotWritten(error: error.localizedDescription)))
            return nil
        }
        capture = flattenedCapture()
        written = editor.documentJson()
        host?.editorDidFlatten(capture)
        return host?.editorDragCopy(capture)
    }

    /// The capture after its file was rewritten: the flattened pixel size,
    /// and its saved location marked stale (it holds the older pixels).
    private func flattenedCapture() -> Capture {
        let size = editor.finalSize()
        return capture.rewritten(pixelSize: CGSize(width: Int(size.width), height: Int(size.height)))
    }

    /// The capture was saved from its thumbnail or a pin while this editor
    /// was open. The saved file holds the pixels last flattened, which are
    /// the session file's, so the next edit marks it stale and Save replaces
    /// it instead of writing a second file.
    func captureWasSaved(_ saved: Capture) {
        capture = capture.withSavedLocation(of: saved)
    }

    @objc func copyCapture(_ sender: Any?) {
        flatten { [weak self] capture in self?.host?.editorCopy(capture) }
    }

    @objc func saveCapture(_ sender: Any?) {
        flatten { [weak self] capture in
            guard let self else { return }
            if let projectURL { writeProject(to: projectURL) } else { save(capture, askingWhere: false) }
        }
    }

    @objc func saveCaptureAs(_ sender: Any?) {
        flatten { [weak self] capture in self?.save(capture, askingWhere: true) }
    }

    @discardableResult
    private func save(_ capture: Capture, askingWhere: Bool) -> Bool {
        guard let saved = host?.editorSave(capture, askingWhere: askingWhere) else { return false }
        self.capture = saved
        projectURL = nil
        return true
    }

    /// Saves everything, still editable, as a project at `url`. The capture
    /// does not count as saved: no image file was written.
    @discardableResult
    func writeProject(to url: URL) -> Bool {
        resupplyAddedImages()
        do {
            try ProjectFile(editor: editor, decoded: decoded).write(to: url)
            projectURL = url
            return true
        } catch {
            host?.showError(String(localized: .errorCaptureNotSaved(error: error.localizedDescription)))
            return false
        }
    }

    /// This window shows the project at `url`; `pictures` are files of its
    /// added images, read again should the session let one go.
    func adoptProject(at url: URL, pictures: [String: URL]) {
        projectURL = url
        addedImageSources.merge(pictures) { $1 }
    }

    @objc func uploadCapture(_ sender: Any?) {
        guard host?.isCloudAvailable == true else { return }
        flatten { [weak self] capture in self?.host?.editorUpload(capture) }
    }

    @objc func pinCapture(_ sender: Any?) {
        flatten { [weak self] capture in self?.host?.editorPin(capture) }
    }

    @objc func done(_ sender: Any?) {
        // Crop mode ends with Crop or Cancel first.
        guard editor.tool() != .crop else { return }
        flatten { [weak self] capture in
            guard let self else { return }
            self.onDone?(capture)
            self.close()
        }
    }

    // Copy in the Edit menu is Copy Object while the canvas has the
    // keyboard; a text field being edited handles its own copy first.
    @objc func copy(_ sender: Any?) { copyObject() }

    @objc func undo(_ sender: Any?) {
        guard !isExporting else { return }
        endBackgroundAdjust()
        canvas.handle(editor.undo())
        refreshControls()
    }

    @objc func redo(_ sender: Any?) {
        guard !isExporting else { return }
        endBackgroundAdjust()
        canvas.handle(editor.redo())
        refreshControls()
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(undo(_:)): return !isExporting && editor.canUndo()
        case #selector(redo(_:)): return !isExporting && editor.canRedo()
        case #selector(uploadCapture(_:)): return !isExporting && host?.isCloudAvailable == true
        case #selector(paste(_:)): return !isExporting && pasteboard.availableType(from: [Self.annotationType]) != nil
        default: return !isExporting
        }
    }

    // MARK: Window

    /// Shows the window, focused on the canvas.
    func show() {
        guard let window else { return }
        let wasOpen = isOpen
        isOpen = true
        ScreenPresence.show(self)
        // Anything AppKit did to the frame while ordering it front is done.
        tracksFrame = true
        window.makeFirstResponder(canvas)
        if !wasOpen, showsDockIcon {
            countsForDockIcon = true
            host?.regularWindowDidOpen()
        } else {
            // Without a Dock icon the app stays an accessory; activating it
            // still brings the editor to the front with the keyboard.
            ScreenPresence.activateApp()
        }
    }

    /// Between `show()` and the window closing (tracked here rather than read
    /// from `isVisible`, which stays false under the test runner).
    private var isOpen = false

    // MARK: Remembered frame

    func windowDidMove(_ notification: Notification) {
        rememberFrame()
    }

    func windowDidResize(_ notification: Notification) {
        // A live resize is remembered once, when it ends.
        guard window?.inLiveResize == false else { return }
        rememberFrame()
    }

    func windowDidEndLiveResize(_ notification: Notification) {
        rememberFrame()
    }

    private func rememberFrame() {
        guard tracksFrame, let window, !window.styleMask.contains(.fullScreen), !window.isMiniaturized else { return }
        settings?.editorWindowFrame = window.frame
    }

    func windowDidEnterFullScreen(_ notification: Notification) {
        fitTopBarToTitleBar()
    }

    func windowDidExitFullScreen(_ notification: Notification) {
        fitTopBarToTitleBar()
    }

    func windowDidResignKey(_ notification: Notification) {
        finishTextEditing()
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard !isExporting, !isAsking else { return false }
        finishTextEditing()
        endBackgroundAdjust()
        guard hasChanges else { return true }
        isAsking = true
        askToSave(sender) { [weak self] answer in
            guard let self else { return }
            self.isAsking = false
            switch answer {
            case .save: self.saveAndClose()
            case .discard:
                try? self.editor.loadDocument(json: self.written)
                self.close()
            case .cancel: break
            }
        }
        return false
    }

    /// Whether something was drawn or changed that no picture holds yet.
    var hasChanges: Bool { !SaveQuestion.isSame(written, editor.documentJson()) }

    /// Stays open when the file could not be written, or was not chosen.
    private func saveAndClose() {
        flatten { [weak self] capture in
            guard let self else { return }
            if let projectURL {
                guard self.writeProject(to: projectURL) else { return }
            } else {
                guard self.save(capture, askingWhere: false) else { return }
            }
            self.close()
        }
    }

    func windowWillClose(_ notification: Notification) {
        isOpen = false
        finishTextEditing()
        endBackgroundAdjust()
        if let colorPanelObserver { NotificationCenter.default.removeObserver(colorPanelObserver) }
        colorPanelObserver = nil
        if countsForDockIcon {
            countsForDockIcon = false
            host?.regularWindowDidClose()
        }
        onClose?()
    }
}

/// The editor's window: editor shortcuts with Command run before the menus
/// see them, so they follow Settings → Shortcuts.
final class EditorWindow: NSWindow {
    var shortcutHandler: ((NSEvent) -> Bool)?

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if shortcutHandler?(event) == true { return true }
        return super.performKeyEquivalent(with: event)
    }

    // A window answers `undo:` and `redo:` from its own undo manager, which
    // holds none of the drawings, and it is asked before the controller. So
    // they are handed on, except while a text box is being typed in.
    private var drawings: EditorWindowController? { windowController as? EditorWindowController }
    private var typing: UndoManager? { (firstResponder as? NSText)?.undoManager }

    @objc func undo(_ sender: Any?) {
        if let typing { typing.undo() } else { drawings?.undo(sender) }
    }

    @objc func redo(_ sender: Any?) {
        if let typing { typing.redo() } else { drawings?.redo(sender) }
    }

    override func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(EditorMenuActions.undo(_:)): typing?.canUndo ?? drawings?.validateMenuItem(menuItem) ?? false
        case #selector(EditorMenuActions.redo(_:)): typing?.canRedo ?? drawings?.validateMenuItem(menuItem) ?? false
        default: super.validateMenuItem(menuItem)
        }
    }
}
