import AppKit
import Combine

/// What a card shows is going on with its capture.
enum CardStatus: Equatable {
    case idle
    /// Its GIF is being made: the file is not there yet.
    case making(Double)
    case uploading(Double)
    case done(link: String, isPublic: Bool)
    case failed(String)
}

/// Actions that belong to later features (the editor, Drive upload) or to
/// another controller (pins). Implemented by `AppEnvironment`.
@MainActor
protocol CaptureHooks: AnyObject {
    func annotate(_ capture: Capture)
    /// Opens the Trim window for a video.
    func trim(_ capture: Capture)
    /// Whether the editor or the Trim window has the capture open.
    func isOpenInAnEditor(_ id: UUID) -> Bool
    /// Whether upload controls exist (see `AppEnvironment.isCloudAvailable`).
    var isCloudAvailable: Bool { get }
    func upload(_ capture: Capture)
    func pin(_ capture: Capture)
    /// The capture was saved from a thumbnail or a pin; every other copy of
    /// it (an open editor above all) must learn the saved location, or a
    /// later Save would write a second file beside the earlier one.
    func captureDidSave(_ capture: Capture)
    /// The card's menu changed the picture itself.
    func captureWasRewritten(_ capture: Capture)
}

/// The floating thumbnails shown after each capture.
@MainActor
final class QuickAccessController: CapturePresenting, ThumbnailViewDelegate {
    /// Where save failures are reported.
    weak var errors: ErrorPresenting?
    /// Where it is told what became of a capture whose card went away.
    weak var notices: NoticePresenting?
    /// Called with captures that can no longer come back: deleted, or fallen
    /// off the recently closed list.
    var onForgotten: ((UUID) -> Void)?
    /// Called when the user deletes a capture (not when a card closes).
    var onDeleted: ((UUID) -> Void)?
    /// Called when the user calls off the GIF being made for a card, before
    /// the card goes.
    var onCancelled: ((UUID) -> Void)?
    /// Called when the user calls off a card's upload.
    var onCancelUpload: ((UUID) -> Void)?
    /// Whether the capture is being uploaded: from the press, including while
    /// the destination is asked whether it is ready. A card is not closed by
    /// its time meanwhile.
    var isUploading: (UUID) -> Bool = { _ in false }
    /// Whether the capture's Trim window is writing it. Its card's Upload
    /// waits meanwhile, as its Trim waits for an upload.
    var isTrimBeingSaved: (UUID) -> Bool = { _ in false }

    /// Temporary copies for drag-out. `AppEnvironment` points this at its
    /// own `CaptureStore`.
    var dragCopies = DragCopyJanitor(store: CaptureStore(root: CaptureStore.defaultRoot))

    /// The tips that come with some captures; nil for none.
    var tips: QuickTips?
    private(set) var tipPanel: QuickTipPanel?

    private let settings: AppSettings
    private let actions: CaptureActions
    private weak var hooks: CaptureHooks?

    private var stack = QuickAccessStack()
    private(set) var panels: [UUID: QuickAccessPanel] = [:]
    /// Where each card is, or is on its way to.
    private(set) var restingFrames: [UUID: CGRect] = [:]
    private var statuses: [UUID: CardStatus] = [:]
    private var hovered: Set<UUID> = []
    /// The large look at the card under the pointer.
    let preview = CardPreview()
    /// Space, held from the whole system while the pointer is on a card: a
    /// card has no keyboard until it is clicked.
    var previewKey: ChordRegistering = CarbonChordHotKeys(signature: CarbonChordHotKeys.previewSignature)
    /// The card Space is held for.
    private var previewKeyCard: UUID?
    /// Cards whose Copy shows its check mark, with the cancel of their close.
    private var copiedCards: [UUID: () -> Void] = [:]
    /// Cancels for pending auto-close and close-after-upload timers.
    private var autoCloseTimers: [UUID: () -> Void] = [:]
    /// The display the pointer was on when the latest capture arrived.
    private var activeDisplay: CGDirectDisplayID?

    /// Runs `work` after a delay and returns a cancel. Tests replace it.
    var schedule: (TimeInterval, @escaping @MainActor () -> Void) -> () -> Void = { delay, work in
        let timer = Timer(timeInterval: delay, repeats: false) { _ in MainActor.assumeIsolated { work() } }
        RunLoop.main.add(timer, forMode: .common)
        return { timer.invalidate() }
    }
    /// The keyboard modifiers now (Option at drop, Option-click on Save).
    var modifierFlags: () -> NSEvent.ModifierFlags = { NSEvent.modifierFlags }
    /// Move to Trash. Tests replace it.
    var trash: (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }
    /// Opens a recording in the app its kind of file opens in.
    var openFile: (URL) -> Void = { NSWorkspace.shared.open($0) }
    /// The display under the pointer.
    var pointerDisplay: () -> CGDirectDisplayID? = { NSScreen.underPointer?.displayID }

    /// How long "Link copied" shows before Close after uploading closes the card.
    static let closeAfterUploadDelay = OverlayLayout.statusShowTime
    private var observers: [AnyCancellable] = []
    private var screenObserver: NSObjectProtocol?

    init(settings: AppSettings, actions: CaptureActions, hooks: CaptureHooks) {
        self.settings = settings
        self.actions = actions
        self.hooks = hooks
        // @Published fires before the value changes; lay out on the next turn.
        settings.$overlaySide
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.layout(animated: true) } }
            .store(in: &observers)
        settings.$moveOverlayToActiveScreen
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.layout(animated: true) } }
            .store(in: &observers)
        // Open cards take the new size at once.
        settings.$overlaySize
            .dropFirst()
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.rebuildCards() } }
            .store(in: &observers)
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.layout(animated: false) }
        }
    }

    deinit {
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
    }

    // MARK: Public

    /// Hide/Show Overlays: every card is out of sight until shown again or
    /// a new capture arrives.
    private(set) var isHidden = false
    /// While an area or a window is being chosen the cards are out of the way.
    private(set) var isAside = false

    func toggleVisibility() {
        isHidden.toggle()
        showOrHide()
    }

    /// Takes the cards off the screen at once, or puts them back. They keep
    /// their places, and cards the user hid stay hidden.
    func standAside(_ aside: Bool) {
        guard aside != isAside else { return }
        isAside = aside
        showOrHide()
    }

    private func showOrHide() {
        if isHidden || isAside {
            panels.values.forEach { $0.orderOut(nil) }
            leaving.forEach { $0.orderOut(nil) }
            tipPanel?.orderOut(nil)
            forgetPointer()
        } else {
            panels.values.forEach { $0.present() }
            layout(animated: false)
        }
    }

    /// Save All Overlays: the Save button's action (Save button behavior) on
    /// every card, oldest first.
    func saveAll() {
        var files: [URL] = []
        for capture in stack.visible where !isMaking(capture.id) {
            guard stack.item(id: capture.id) != nil else { continue }
            let asks = settings.saveButtonBehavior == .askEveryTime
            if let file = save(capture, using: asks ? actions.saveAs : actions.save) { files.append(file) }
        }
        tellSaved(files)
    }

    /// The freshest copy of a capture this controller holds (shown or
    /// recently closed).
    func capture(id: UUID) -> Capture? {
        stack.item(id: id) ?? stack.recentlyClosedItem(id: id)
    }

    func present(_ capture: Capture) {
        if isHidden {
            isHidden = false
            if !isAside { panels.values.forEach { $0.present() } }
        }
        activeDisplay = pointerDisplay() ?? capture.displayID
        stack.add(capture)
        retireEvicted()
        if tipPanel == nil, let tip = tips?.next(for: capture.media) { tipPanel = QuickTipPanel(tip) { [weak self] in self?.dismissTip() } }
        layout(animated: true)
        panels.values.forEach { $0.endNewestOutline() }
        if stack.visible.count > 1 { panels[capture.id]?.showNewestOutline() }
        scheduleAutoClose(capture.id)
    }

    /// Slides out and closes the thumbnails the stack retired to make room.
    private func retireEvicted() {
        for capture in stack.drainEvicted() {
            forget(capture.id)
            if let panel = panels.removeValue(forKey: capture.id) { leave(panel) }
        }
    }

    /// Cards on their way off the screen.
    private var leaving: Set<QuickAccessPanel> = []

    /// The card slides off its side of the screen and fades; it takes no more
    /// clicks, and gives the keyboard back.
    private func leave(_ panel: QuickAccessPanel) {
        guard panel.isVisible, Motion.Pace.leave.currentDuration > 0 else { return panel.orderOut(nil) }
        panel.releaseKeyboard()
        panel.ignoresMouseEvents = true
        panel.endNewestOutline()
        panel.thumbnail.pointerLeft()
        leaving.insert(panel)
        // Behind the cards that take its place.
        let others = Set(panels.values.filter { $0 !== panel && $0.isVisible }.map(\.surround.windowNumber))
        if let lowest = NSWindow.windowNumbers(options: [])?.last(where: { others.contains($0.intValue) }) {
            panel.order(.below, relativeTo: lowest.intValue)
        }
        let target = OverlayLayout.retiredFrame(from: panel.frame, side: settings.overlaySide)
        WindowSlide.move(panel, to: target.origin, at: .leave) { [weak self] in
            panel.orderOut(nil)
            self?.leaving.remove(panel)
        }
        Motion.animate(at: .leaveFade) { panel.fade(to: OverlayLayout.leavingOpacity, surround: 0) }
    }

    /// Same capture, new file contents or savedURL (after editing or saving).
    func update(_ capture: Capture) {
        stack.replace(capture)
        if let panel = panels[capture.id] {
            panel.thumbnail.setImage(Self.thumbnailImage(for: capture, cardSize: cardSize))
            panel.thumbnail.setMedia(capture.media, duration: capture.duration, fileSize: Self.fileSize(of: capture))
        }
        layout(animated: true)
    }

    /// Takes the saved location of a capture saved elsewhere.
    func adoptSavedLocation(of saved: Capture) {
        guard let current = stack.item(id: saved.id) ?? stack.recentlyClosedItem(id: saved.id) else { return }
        stack.replace(current.withSavedLocation(of: saved))
    }

    func restoreRecentlyClosed() {
        while let capture = stack.restoreLast() {
            if FileManager.default.fileExists(atPath: capture.fileURL.path) {
                retireEvicted()
                layout(animated: true)
                scheduleAutoClose(capture.id)
                return
            }
            stack.remove(id: capture.id)
            retireEvicted()
        }
    }

    func closeAll() {
        for capture in stack.items { forget(capture.id) }
        stack.closeAll()
        layout(animated: true)
    }

    /// True while the capture is shown or can still be restored.
    func contains(id: UUID) -> Bool {
        stack.contains(id: id)
    }

    /// True while the capture's thumbnail is shown.
    func isShowing(id: UUID) -> Bool {
        stack.item(id: id) != nil
    }

    /// Reports captures the stack can no longer restore.
    private func reportForgotten() {
        for capture in stack.drainForgotten() {
            onForgotten?(capture.id)
        }
    }

    /// A capture without a card has the status when it gets one.
    func setStatus(_ status: CardStatus, for id: UUID) {
        let wasMaking = isMaking(id)
        var wasUploading = false
        if case .uploading = statuses[id] { wasUploading = true }
        // How an upload ended is not kept for a card that is not there.
        var isOutcome = false
        if case .done = status { isOutcome = true } else if case .failed = status { isOutcome = true }
        statuses[id] = status == .idle || (isOutcome && panels[id] == nil) ? nil : status
        panels[id]?.thumbnail.setStatus(status)
        switch status {
        case .done where settings.closeAfterUploading && isUploadAvailable: scheduleCloseAfterUpload(id)
        case .done, .failed: scheduleAutoClose(id)
        case .idle where wasMaking: if stack.item(id: id) != nil { scheduleAutoClose(id) }
        // A cancelled upload: a time that ran out meanwhile begins again.
        case .idle where wasUploading: resumeAutoClose(id)
        case .idle, .making, .uploading: break
        }
    }

    /// The status kept for the capture's card; nil when none is.
    func status(for id: UUID) -> CardStatus? { statuses[id] }

    /// Whether a card on screen shows the capture now: not closed, not
    /// retired, and the overlays not hidden.
    func showsCard(for id: UUID) -> Bool { !isHidden && panels[id] != nil }

    /// Whether the capture's GIF is still being made. Until then its file is
    /// the movie, which nobody asked for.
    func isMaking(_ id: UUID) -> Bool {
        if case .making = statuses[id] { return true }
        return false
    }

    /// Whether the capture is uploading: under way, or shown so from the
    /// press while the destination is asked whether it is ready.
    private func isUploadInProgress(_ id: UUID) -> Bool {
        if case .uploading = statuses[id] { return true }
        return isUploading(id)
    }

    /// The capture of a shown card, once its file is there.
    private func usable(_ id: UUID) -> Capture? { isMaking(id) ? nil : stack.item(id: id) }

    // MARK: Closing

    /// Closes one thumbnail; Restore Recently Closed can bring it back.
    func close(id: UUID) {
        close(id)
    }

    private func close(_ id: UUID) {
        forget(id)
        stack.close(id: id)
        layout(animated: true)
    }

    private func forget(_ id: UUID) {
        actions.names.settle(id)
        dragCopies.captureClosed(id)
        autoCloseTimers.removeValue(forKey: id)?()
        copiedCards.removeValue(forKey: id)?()
        hovered.remove(id)
        pointerDidChange()
        // The GIF is made whether its card is there or not.
        if !isMaking(id) { statuses[id] = nil }
    }

    // MARK: Auto-close

    private func scheduleAutoClose(_ id: UUID) {
        autoCloseTimers.removeValue(forKey: id)?()
        guard let seconds = settings.autoCloseSeconds else { return }
        autoCloseTimers[id] = schedule(seconds) { [weak self] in self?.autoCloseFired(id) }
    }

    /// What kept a card is over: its time begins again, if it ran out.
    func resumeAutoClose(_ id: UUID) {
        if autoCloseTimers[id] == nil, stack.item(id: id) != nil { scheduleAutoClose(id) }
    }

    private func autoCloseFired(_ id: UUID) {
        autoCloseTimers[id] = nil
        guard let capture = stack.item(id: id) else { return }
        if hovered.contains(id) { return }                       // restarts when the pointer leaves
        if actions.names.isAsking(for: id) { return }            // restarts when the name is given
        if case .uploading = statuses[id] { return }             // restarts when the upload ends
        if isUploading(id) { return }                            // likewise
        if isMaking(id) { return }                               // restarts when the GIF is made
        if hooks?.isOpenInAnEditor(id) == true { return }        // restarts when that closes
        switch settings.autoCloseAction {
        case .close:
            close(id)
        case .saveAndClose:
            // Saved already (from the editor, say): nothing more to keep.
            guard capture.savedURL == nil else { close(id); return }
            do {
                let saved = capture.saved(at: try actions.saveToExportLocation(capture))
                stack.replace(saved)
                hooks?.captureDidSave(saved)
                close(id)
            } catch {
                // The card stays, so the capture is not lost.
                errors?.show(String(localized: .errorCaptureNotSaved(error: error.localizedDescription)))
            }
        }
    }

    /// The question for the capture's name ended.
    func nameWasSettled(_ id: UUID) {
        if autoCloseTimers[id] == nil, stack.item(id: id) != nil { scheduleAutoClose(id) }
    }

    /// Close after uploading: the card closes once "Link copied" was seen.
    private func scheduleCloseAfterUpload(_ id: UUID) {
        autoCloseTimers.removeValue(forKey: id)?()
        autoCloseTimers[id] = schedule(Self.closeAfterUploadDelay) { [weak self] in
            guard let self, self.stack.item(id: id) != nil else { return }
            self.autoCloseTimers[id] = nil
            self.close(id)
        }
    }

    // MARK: Layout

    private func layout(animated: Bool) {
        reportForgotten()
        let visible = stack.visible
        let visibleIDs = Set(visible.map(\.id))
        for (id, panel) in panels where !visibleIDs.contains(id) {
            panels[id] = nil
            leave(panel)
        }
        pointerDidChange()

        // Each card goes on its capture's display, or all on the active one.
        var byScreen: [CGDirectDisplayID: (screen: NSScreen, captures: [Capture])] = [:]
        for capture in visible {                                  // oldest first: bottom up
            let display = OverlayLayout.display(for: capture.displayID, activeDisplay: activeDisplay,
                                                moveToActiveScreen: settings.moveOverlayToActiveScreen)
            guard let screen = NSScreen.screen(for: display) ?? NSScreen.main ?? NSScreen.screens.first else { continue }
            let key = screen.displayID ?? 0
            byScreen[key, default: (screen, [])].captures.append(capture)
        }

        let cardSize = self.cardSize
        restingFrames.removeAll()
        for (_, group) in byScreen {
            let frames = OverlayLayout.frames(count: group.captures.count, cardSize: cardSize,
                                              visibleFrame: OverlayLayout.area(of: group.screen), side: settings.overlaySide)
            for (capture, frame) in zip(group.captures, frames) {
                restingFrames[capture.id] = frame
                if let panel = panels[capture.id] {
                    move(panel, to: frame, animated: animated)
                } else {
                    show(capture, at: frame, animated: animated)
                }
            }
        }
        placeTip(over: visible.last.flatMap { restingFrames[$0.id] }, animated: animated)
    }

    // MARK: Tip

    /// Over the newest card, and gone with the last one.
    private func placeTip(over card: CGRect?, animated: Bool) {
        guard let panel = tipPanel else { return }
        guard let card else { return dismissTip() }
        guard !isHidden, !isAside, let screen = NSScreen.screens.first(where: { $0.frame.intersects(card) }),
              let frame = OverlayLayout.tipFrame(size: panel.frame.size, over: card, visibleFrame: screen.visibleFrame, side: settings.overlaySide) else {
            return panel.orderOut(nil)
        }
        if panel.isVisible, animated { return WindowSlide.move(panel, to: frame.origin, at: .settle) }
        WindowSlide.stop(panel)
        panel.setFrame(frame, display: true)
        guard !panel.isVisible else { return }
        panel.setAlpha(animated ? 0 : 1)
        panel.present()
        if animated { Motion.animate(at: .arriveFade) { panel.fade(to: 1) } }
    }

    private func dismissTip() {
        guard let panel = tipPanel else { return }
        tipPanel = nil
        panel.ignoresMouseEvents = true
        guard panel.isVisible else { return panel.orderOut(nil) }
        Motion.animate(at: .leaveFade, { panel.fade(to: 0) }, completion: { panel.orderOut(nil) })
    }

    private func move(_ panel: QuickAccessPanel, to frame: CGRect, animated: Bool) {
        let goal = WindowSlide.target(of: panel)
        guard goal != frame.origin, goal != nil || panel.frame != frame else { return }
        if animated {
            // Its buttons show on the way when it goes to where the pointer is.
            if panel.isVisible, frame.contains(NSEvent.mouseLocation) { panel.thumbnail.pointerIsInside() }
            WindowSlide.move(panel, to: frame.origin, at: .settle) { [weak self] in self?.checkPointer(over: panel) }
        } else {
            WindowSlide.stop(panel)
            panel.setFrame(frame, display: true)
        }
    }

    /// A card that moved under a still pointer shows its buttons.
    private func checkPointer(over panel: QuickAccessPanel) {
        guard panel.isVisible, panels[panel.thumbnail.captureID] === panel, ScreenPresence.isOurs(at: NSEvent.mouseLocation),
              panel.frame.contains(NSEvent.mouseLocation) else { return }
        panel.thumbnail.pointerIsInside()
    }

    /// Every card's size at the current Overlay size step.
    var cardSize: CGSize { OverlayLayout.cardSize(scale: settings.overlayScale) }

    /// Rebuilds every open card at the current size.
    private func rebuildCards() {
        for panel in panels.values { panel.orderOut(nil) }
        panels.removeAll()
        forgetPointer()
        layout(animated: false)
    }

    /// Upload controls appear only when an upload backend exists.
    var isUploadAvailable: Bool { hooks?.isCloudAvailable ?? false }

    /// A thumbnail view for `capture`, wired to this controller.
    func makeThumbnail(for capture: Capture, size: CGSize) -> ThumbnailView {
        let thumbnail = ThumbnailView(captureID: capture.id, image: Self.thumbnailImage(for: capture, cardSize: size), size: size,
                                      showsUpload: isUploadAvailable, media: capture.media, duration: capture.duration,
                                      fileSize: Self.fileSize(of: capture))
        thumbnail.delegate = self
        return thumbnail
    }

    private func show(_ capture: Capture, at frame: CGRect, animated: Bool) {
        let thumbnail = makeThumbnail(for: capture, size: frame.size)
        if let status = statuses[capture.id] { thumbnail.setStatus(status) }
        let panel = QuickAccessPanel(thumbnail: thumbnail, frame: frame)
        panels[capture.id] = panel
        if isHidden || isAside {
            return
        } else if animated {
            panel.setFrame(OverlayLayout.arrivingFrame(to: frame, side: settings.overlaySide), display: false)
            panel.setAlpha(0)
            panel.present()
            WindowSlide.move(panel, to: frame.origin, at: .arrive) { [weak self] in self?.checkPointer(over: panel) }
            Motion.animate(at: .arriveFade) { panel.fade(to: 1) }
        } else {
            panel.present()
        }
    }

    /// How large a recording's file is.
    private static func fileSize(of capture: Capture) -> Int64? {
        guard capture.media.isRecording else { return nil }
        return (try? capture.fileURL.resourceValues(forKeys: [.fileSizeKey]))?.fileSize.map(Int64.init)
    }

    /// A downsampled image for the card, so a 6K capture is not decoded in
    /// full just to show a card's worth of it. Its size is in the capture's own
    /// points, which is what the card fits it by.
    private static func thumbnailImage(for capture: Capture, cardSize: CGSize) -> NSImage? {
        let scale = NSScreen.screen(for: capture.displayID)?.backingScaleFactor ?? 2
        let picture = try? PosterFrame.part(OverlayLayout.keptPart(of: capture.pointSize, in: cardSize), of: capture.fileURL, media: capture.media,
                                             pointSize: capture.pointSize, zoom: OverlayLayout.zoom(for: capture.pointSize, in: cardSize), scale: scale)
        return picture.map { NSImage(cgImage: $0.image, size: $0.size) }
    }

    // MARK: ThumbnailViewDelegate

    func thumbnailCopy(_ id: UUID) {
        guard copiedCards[id] == nil, let capture = usable(id) else { return }
        actions.copy(capture)
        guard let panel = panels[id], panel.isVisible, !Motion.reducesMotion else { return close(id) }
        // The button says it is done before the card goes.
        panel.thumbnail.showCopied()
        copiedCards[id] = schedule(Self.copiedShowTime) { [weak self] in
            self?.copiedCards[id] = nil
            self?.close(id)
        }
    }

    /// How long the check mark shows on Copy before the card goes.
    static let copiedShowTime: TimeInterval = 0.23

    /// The Save button: the export location or the Save panel, as Save
    /// button behavior says; Option-click does the other.
    func thumbnailSave(_ id: UUID) {
        guard let capture = usable(id) else { return }
        let asks = (settings.saveButtonBehavior == .askEveryTime) != modifierFlags().contains(.option)
        tellSaved([save(capture, using: asks ? actions.saveAs : actions.save)].compactMap { $0 })
    }

    private func saveAs(_ id: UUID) {
        guard let capture = stack.item(id: id) else { return }
        tellSaved([save(capture, using: actions.saveAs)].compactMap { $0 })
    }

    private func tellSaved(_ files: [URL]) {
        Notice.saved(files).map { notices?.show($0) }
    }

    /// Where the capture went; nil when it was called off or failed, which
    /// `errors` tells.
    private func save(_ capture: Capture, using operation: (Capture) throws -> URL?) -> URL? {
        do {
            guard let url = try operation(capture) else { return nil }   // cancelled
            let saved = capture.saved(at: url)
            stack.replace(saved)
            hooks?.captureDidSave(saved)
            close(capture.id)
            return url
        } catch {
            errors?.show(String(localized: .errorCaptureNotSaved(error: error.localizedDescription)))
            return nil
        }
    }

    func thumbnailClose(_ id: UUID) { close(id) }

    func thumbnailPin(_ id: UUID) {
        guard let capture = stack.item(id: id) else { return }
        hooks?.pin(capture)
    }

    func thumbnailAnnotate(_ id: UUID) {
        guard let capture = stack.item(id: id) else { return }
        hooks?.annotate(capture)
    }

    /// Not while it uploads: a trim would replace the file the upload reads.
    func thumbnailTrim(_ id: UUID) {
        guard let capture = usable(id), capture.media == .video, !isUploadInProgress(id) else { return }
        hooks?.trim(capture)
    }

    /// The saved file, which has a readable name, if there is one.
    func thumbnailOpen(_ id: UUID) {
        guard let capture = usable(id) else { return }
        let saved = capture.savedURL.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
        openFile(saved ?? capture.fileURL)
    }

    func thumbnailUpload(_ id: UUID) {
        guard isUploadAvailable, let capture = usable(id) else { return }
        hooks?.upload(capture)
    }

    func thumbnailCancelUpload(_ id: UUID) {
        onCancelUpload?(id)
    }

    func thumbnailCancel(_ id: UUID) {
        guard isMaking(id) else { return }
        onCancelled?(id)
        statuses[id] = nil
        delete(id)
    }

    func thumbnailHoverChanged(_ id: UUID, isInside: Bool) {
        if isInside {
            hovered.insert(id)
            pointerDidChange()
        } else {
            hovered.remove(id)
            pointerDidChange()
            resumeAutoClose(id)
        }
    }

    /// The eye or Space: opens the preview, or closes it.
    func thumbnailPreview(_ id: UUID) {
        guard preview.captureID != id else { return preview.close() }
        guard let capture = usable(id), let card = restingFrames[id],
              let screen = NSScreen.screens.first(where: { $0.frame.intersects(card) }) else { return }
        preview.show(capture, at: OverlayLayout.previewFrame(pointSize: capture.pointSize, pixelSize: capture.pixelSize, beside: card,
                                                             visibleFrame: screen.visibleFrame, side: settings.overlaySide))
    }

    /// Space is held, and a preview stays, only for a card on screen with the
    /// pointer on it.
    private func pointerDidChange() {
        let card = isHidden ? nil : hovered.first { panels[$0] != nil }
        if preview.captureID != nil, preview.captureID != card { preview.close() }
        guard card != previewKeyCard else { return }
        previewKeyCard = card
        previewKey.register(card.map { id in
            [(Self.spaceKey, 0, { [weak self] in MainActor.assumeIsolated { self?.thumbnailPreview(id) } })]
        } ?? [])
    }

    /// The cards were taken away from under the pointer, which nobody is told.
    private func forgetPointer() {
        let left = hovered
        hovered = []
        pointerDidChange()
        left.forEach(resumeAutoClose)
    }

    private static let spaceKey = 49

    /// A copy with the capture's readable name, so the receiving app does
    /// not see a UUID.
    func thumbnailDragFileURL(_ id: UUID) -> URL? {
        guard let capture = usable(id) else { return nil }
        return dragCopies.copy(capture, name: actions.exportName(for: capture), format: actions.exportFormat(for: capture))
    }

    /// A drop somewhere closes the card when Close after dragging is on,
    /// unless Option is held at the drop.
    func thumbnailDragEnded(_ id: UUID, operation: NSDragOperation) {
        let succeeded = !operation.isEmpty
        dragCopies.dragEnded(id, succeeded: succeeded)
        if succeeded && settings.closeAfterDragging && !modifierFlags().contains(.option) { close(id) }
    }

    func thumbnailSwiping(_ id: UUID, travel: CGVector) {
        guard let panel = panels[id], let resting = restingFrames[id] else { return }
        let offset = canSwipeAway(id) ? CardSwipe.offset(for: travel, side: settings.overlaySide) : 0
        WindowSlide.stop(panel)
        panel.setFrame(resting.offsetBy(dx: offset, dy: 0), display: true)
    }

    func thumbnailSwipeEnded(_ id: UUID, travel: CGVector?) {
        let outcome = travel.map { CardSwipe.outcome(for: $0, side: settings.overlaySide) } ?? .stay
        switch outcome {
        case .close where canSwipeAway(id): close(id)
        case .hide:
            if let panel = panels[id], let resting = restingFrames[id] { panel.setFrame(resting, display: false) }
            if !isHidden { toggleVisibility() }
        case .close, .stay:
            if let panel = panels[id], let resting = restingFrames[id] { move(panel, to: resting, animated: true) }
        }
    }

    /// As its Close button: not while the card shows work under way.
    private func canSwipeAway(_ id: UUID) -> Bool { !isMaking(id) && !isUploadInProgress(id) }

    func thumbnailEscape(_ id: UUID) {
        panels[id]?.releaseKeyboard()
        close(id)
    }

    func thumbnailMenu(_ id: UUID) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let capture = stack.item(id: id)
        /// An item that waits is dimmed, and its tooltip says for what.
        func add(_ title: String, waitsFor reason: String? = nil, _ handler: @escaping (UUID) -> Void) {
            let item = NSMenuItem(title: title, action: #selector(MenuAction.run(_:)), keyEquivalent: "")
            let action = MenuAction { handler(id) }
            item.target = action
            item.representedObject = action   // keeps the target alive with the item
            item.isEnabled = reason == nil
            item.toolTip = reason
            menu.addItem(item)
        }
        func addClosing() {
            add(String(localized: .commonClose)) { [weak self] in self?.close($0) }
            add(String(localized: .cardCloseAll)) { [weak self] _ in self?.closeAll() }
        }
        guard !isMaking(id) else {
            add(String(localized: .cardCancelGif)) { [weak self] in self?.thumbnailCancel($0) }
            menu.addItem(.separator())
            addClosing()
            return menu
        }
        add(String(localized: .commonCopy)) { [weak self] in self?.thumbnailCopy($0) }
        add(String(localized: .commonSaveShort)) { [weak self] in self?.thumbnailSave($0) }
        add(String(localized: .commonSaveAs)) { [weak self] in self?.saveAs($0) }
        if stack.visible.count > 1 { add(String(localized: .cardSaveAll)) { [weak self] _ in self?.saveAll() } }
        let isRecording = capture?.media.isRecording ?? false, saved = capture?.savedURL
        let isVideo = capture?.media == .video
        if !isRecording || isVideo || isUploadAvailable || saved != nil { menu.addItem(.separator()) }
        if isVideo {
            add(String(localized: .cardTrimEllipsis), waitsFor: isUploadInProgress(id) ? TrimWindowController.waitsForUpload : nil) { [weak self] in self?.thumbnailTrim($0) }
        }
        if !isRecording {
            add(String(localized: .cardAnnotate)) { [weak self] in self?.thumbnailAnnotate($0) }
            add(String(localized: .commonPin)) { [weak self] in self?.thumbnailPin($0) }
        }
        if isUploadAvailable {
            // While its capture uploads, the card offers to stop that upload,
            // as its own cancel does; another would do nothing.
            if isUploadInProgress(id) {
                add(String(localized: .cardCancelUpload)) { [weak self] in self?.thumbnailCancelUpload($0) }
            } else {
                add(String(localized: .commonUpload), waitsFor: isTrimBeingSaved(id) ? TrimWindowController.uploadWaitsForTrim : nil) { [weak self] in
                    self?.thumbnailUpload($0)
                }
            }
        }
        if let saved {
            add(String(localized: .cardShowInFinder)) { _ in NSWorkspace.shared.activateFileViewerSelecting([saved]) }
        }
        if let capture, capture.media == .image {
            menu.addItem(.separator())
            let waits = changeWaits(id)
            add(String(localized: .cardFlipHorizontally), waitsFor: waits) { [weak self] in self?.transform($0, .flipHorizontally) }
            if capture.scale > 1 {
                add(String(localized: .cardScaleToOneX), waitsFor: waits) { [weak self] in self?.transform($0, .scaleToOneX) }
            }
        }
        menu.addItem(.separator())
        add(String(localized: .commonDelete)) { [weak self] in self?.delete($0) }
        if saved != nil { add(String(localized: .cardMoveToTrash)) { [weak self] in self?.moveToTrash($0) } }
        addClosing()
        return menu
    }

    // MARK: Changing the picture

    /// Why the picture cannot be changed now; nil when it can.
    private func changeWaits(_ id: UUID) -> String? {
        if hooks?.isOpenInAnEditor(id) == true { return String(localized: .cardWaitsForEditor) }
        return isUploadInProgress(id) ? String(localized: .cardWaitsForUpload) : nil
    }

    private func transform(_ id: UUID, _ change: CardTransform) {
        guard changeWaits(id) == nil, let capture = usable(id) else { return }
        do {
            let changed = try change.apply(to: capture)
            update(changed)
            hooks?.captureWasRewritten(changed)
        } catch {
            errors?.show(String(localized: .errorPictureNotChanged(error: error.localizedDescription)))
        }
    }

    /// The saved file goes to the Trash, and the capture with it. Should the
    /// file stay, so does the card.
    private func moveToTrash(_ id: UUID) {
        guard let saved = stack.item(id: id)?.savedURL else { return }
        do {
            try trash(saved)
        } catch {
            errors?.show(String(localized: .errorNotMovedToTrash(error: error.localizedDescription)))
            return
        }
        delete(id)
        notices?.show(.success(String(localized: .noticeMovedToTrash), saved.lastPathComponent))
    }

    /// Removes the session file and the thumbnail; not restorable.
    private func delete(_ id: UUID) {
        guard let capture = stack.item(id: id) else { return }
        actions.names.dropQuestion(for: id)
        forget(id)
        dragCopies.captureDeleted(id)
        stack.remove(id: id)
        actions.delete(capture)
        layout(animated: true)
        onForgotten?(id)
        onDeleted?(id)
    }
}

/// Bridges a closure to a menu item's target-action.
private final class MenuAction: NSObject {
    private let handler: () -> Void
    init(_ handler: @escaping () -> Void) { self.handler = handler }
    @objc func run(_ sender: Any?) { handler() }
}
