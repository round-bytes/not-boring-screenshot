import AppKit
import Combine

/// All pinned captures.
@MainActor
final class PinController: PinPanelDelegate {
    /// Where save failures are reported.
    weak var errors: ErrorPresenting?
    /// Where what went well is told: a pin does not show it.
    weak var notices: NoticePresenting?

    private let actions: CaptureActions
    private weak var hooks: CaptureHooks?
    private(set) var panels: [PinPanel] = []
    private var isHidden = false
    private let settings: AppSettings?
    private var styleObservers: Set<AnyCancellable> = []
    /// Readably named copies for dragging a pin's file out. Without one the
    /// drag handle does nothing.
    var dragCopies: DragCopyJanitor?
    /// Reads the text in a pin's picture.
    var extractText: ((Capture) -> Void)?

    /// Whether a quick-access card has the keyboard. Replaceable in tests.
    var cardHoldsKeyboard: () -> Bool = { PinController.isCard(NSApp.keyWindow) }

    /// Only a card hands the keyboard to a new pin. The editor and Settings
    /// keep it: their own keys must go on working after Pin is clicked.
    static func isCard(_ keyWindow: NSWindow?) -> Bool {
        keyWindow is QuickAccessPanel
    }
    /// Gives a pin the keyboard. Replaceable in tests.
    var giveKeyboard: (PinPanel) -> Void = { ScreenPresence.makeKey($0) }
    /// Where the pointer is, in global AppKit points. Replaceable in tests.
    var pointerLocation: () -> CGPoint = { NSEvent.mouseLocation }
    /// How often the pointer is looked up while a locked pin is showing. A
    /// locked pin ignores the mouse, so no event says the pointer is over it.
    static let lockWatchInterval: TimeInterval = 1.0 / 30
    private var lockWatch: Timer?

    /// With `settings`, pins take the Pinned screenshots look, and open pins
    /// change as soon as it does.
    init(actions: CaptureActions, hooks: CaptureHooks, settings: AppSettings? = nil) {
        self.actions = actions
        self.hooks = hooks
        self.settings = settings
        guard let settings else { return }
        // `@Published` sends before the property changes, so read on the
        // next turn of the main queue.
        settings.$pinRoundedCorners.combineLatest(settings.$pinShadow, settings.$pinBorder)
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.restyle() } }
            .store(in: &styleObservers)
    }

    var style: PinStyle { settings.map(PinStyle.init(settings:)) ?? .standard }

    private func restyle() {
        let style = style
        panels.forEach { $0.apply(style: style) }
    }

    /// Pins a capture. One pin per capture: pinning it again brings its pin
    /// to the front. Either way hidden pins are shown.
    func pin(_ capture: Capture) {
        isHidden = false
        if let existing = panels.first(where: { $0.capture.id == capture.id }) {
            panels.forEach { ScreenPresence.orderFront($0) }
            ScreenPresence.orderFront(existing)
            focusIfOurs(existing)
            updateLockWatch()
            return
        }
        let screen = NSScreen.screen(for: capture.displayID) ?? NSScreen.underPointer
        let visibleFrame = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 875)
        let room = PinRoom(screen: screen?.frame.size ?? visibleFrame.size, visibleFrame: visibleFrame)
        let origin = PinModel.initialOrigin(for: capture, screenVisibleFrame: visibleFrame, zoom: room.zoom(for: capture.pointSize))
        let panel = PinPanel(capture: capture, origin: origin, style: style, room: room)
        panel.pinDelegate = self
        panels.append(panel)
        panels.forEach { ScreenPresence.orderFront($0) }
        // Pinned under the pointer: show the controls without waiting for
        // the pointer to move.
        if panel.frame.contains(pointerLocation()) { panel.pointerChanged(inside: true, animated: false) }
        focusIfOurs(panel)
        updateLockWatch()
    }

    /// A pin made while a card has the keyboard (the card was clicked)
    /// takes it from the card, so Esc closes the pin and not the card.
    /// Typing in another app, or in the editor, is never interrupted.
    private func focusIfOurs(_ panel: PinPanel) {
        guard !panel.isLocked, cardHoldsKeyboard() else { return }
        giveKeyboard(panel)
    }

    /// Reloads every pin of this capture (after annotating).
    func update(_ capture: Capture) {
        for panel in panels where panel.capture.id == capture.id {
            panel.update(capture)
        }
    }

    /// Takes the saved location of a capture saved elsewhere.
    func adoptSavedLocation(of saved: Capture) {
        for panel in panels where panel.capture.id == saved.id {
            panel.setCapture(panel.capture.withSavedLocation(of: saved))
        }
    }

    /// Called after the last pin of a capture closes.
    var onUnpinned: ((UUID) -> Void)?

    func isPinned(id: UUID) -> Bool {
        panels.contains { $0.capture.id == id }
    }

    func toggleVisibility() {
        isHidden.toggle()
        for panel in panels {
            if isHidden { panel.orderOut(nil) } else { ScreenPresence.orderFront(panel) }
        }
        updateLockWatch()
    }

    func closeAll() {
        let ids = Set(panels.map(\.capture.id))
        panels.forEach {
            $0.removeUnlockButton()
            $0.orderOut(nil)
        }
        panels.removeAll()
        ids.forEach {
            dragCopies?.captureClosed($0)
            onUnpinned?($0)
        }
        updateLockWatch()
    }

    func unlockAll() {
        panels.forEach { $0.setLocked(false) }
    }

    // MARK: Locked pins

    /// Shows the unlock button of each locked pin the pointer is over.
    func checkPointer() {
        let pointer = pointerLocation()
        panels.forEach { $0.pointerSeen(inside: $0.hoverRegion.contains(pointer)) }
    }

    /// Whether the pointer is being watched (a locked pin is on screen).
    var isWatchingPointer: Bool { !isHidden && panels.contains(where: \.isLocked) }

    /// Watches the pointer only while a locked pin is on screen.
    private func updateLockWatch() {
        guard isWatchingPointer else {
            lockWatch?.invalidate()
            lockWatch = nil
            return
        }
        checkPointer()
        guard lockWatch == nil, ScreenPresence.isEnabled else { return }
        let timer = Timer(timeInterval: Self.lockWatchInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkPointer() }
        }
        timer.tolerance = Self.lockWatchInterval / 2
        RunLoop.main.add(timer, forMode: .common)
        lockWatch = timer
    }

    // MARK: PinPanelDelegate

    func pinCopy(_ panel: PinPanel) {
        notices?.show(.copy(worked: actions.copy(panel.capture)))
    }

    func pinSave(_ panel: PinPanel) {
        do {
            guard let url = try actions.saveAs(panel.capture) else { return }   // cancelled
            hooks?.captureDidSave(panel.capture.saved(at: url))
            Notice.saved([url]).map { notices?.show($0) }
        } catch {
            errors?.show(String(localized: .errorCaptureNotSaved(error: error.localizedDescription)))
        }
    }

    func pinAnnotate(_ panel: PinPanel) {
        hooks?.annotate(panel.capture)
    }

    var pinCanUpload: Bool { hooks?.isCloudAvailable ?? false }

    func pinUpload(_ panel: PinPanel) {
        hooks?.upload(panel.capture)
    }

    func pinExtractText(_ panel: PinPanel) {
        extractText?(panel.capture)
    }

    var pinHasOthers: Bool { panels.count > 1 }

    func pinCloseAll() { closeAll() }

    func pinClose(_ panel: PinPanel) {
        panel.removeUnlockButton()
        panel.orderOut(nil)
        panels.removeAll { $0 === panel }
        if !isPinned(id: panel.capture.id) {
            dragCopies?.captureClosed(panel.capture.id)
            onUnpinned?(panel.capture.id)
        }
        updateLockWatch()
    }

    func pinDragFileURL(_ panel: PinPanel) -> URL? {
        dragCopies?.copy(panel.capture, name: actions.exportName(for: panel.capture), format: (settings?.fileFormat ?? .png).fitting(panel.capture.pixelSize))
    }

    func pinDragEnded(_ panel: PinPanel, operation: NSDragOperation) {
        dragCopies?.dragEnded(panel.capture.id, succeeded: !operation.isEmpty)
    }

    func pinLockChanged(_ panel: PinPanel) {
        // A locked pin hears nothing from the mouse, so on unlocking ask
        // where the pointer is instead of trusting the last report.
        if !panel.isLocked { panel.pointerChanged(inside: panel.frame.contains(pointerLocation())) }
        updateLockWatch()
    }
}
