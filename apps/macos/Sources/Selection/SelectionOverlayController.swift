import AppKit
import Combine

/// The area and window selection overlay: one borderless panel per screen,
/// created ahead of time so showing it costs nothing.
@MainActor
final class SelectionOverlayController: SelectionProviding {
    private(set) var mode: SelectionMode = .area
    private(set) var highlightedWindow: WindowInfo?
    private(set) var pointer: CGPoint?

    /// The drag in progress, with the display it started on.
    private(set) var drag: SelectionModel?
    private var dragDisplayID: CGDirectDisplayID = 0

    /// The adjustable selection (All-In-One), nil in a plain capture. It
    /// stays up until `finishAdjusting` or a cancel.
    private(set) var adjusted: SelectionModel?
    private(set) var adjustedDisplayID: CGDirectDisplayID = 0
    /// What the pointer is doing to it, from the button going down.
    private var gesture: Gesture?
    private enum Gesture {
        /// Each drag starts again from `base`, so nothing adds up wrongly at
        /// the screen's edges.
        case move(from: CGPoint, base: SelectionModel)
        case resize(SelectionHandle, grab: CGSize, base: SelectionModel)
        /// A new selection; `base` comes back when it was only a click.
        case draw(base: SelectionModel, displayID: CGDirectDisplayID)
    }
    /// The adjustable selection changed, or the overlay went into or out of
    /// window picking: the panels follow.
    var onAdjusted: (() -> Void)?
    /// A key the overlay itself has no use for while adjusting; true when it
    /// was used.
    var onKey: ((NSEvent) -> Bool)?
    /// Where the panels over the overlay are, in global points: the pointer
    /// is a plain arrow there.
    var panelFrames: () -> [CGRect] = { [] }

    /// An area or a window is being chosen, or no longer. Not told of an
    /// adjustable selection.
    var onChoosing: ((Bool) -> Void)?

    private var windows: [WindowInfo]?
    /// Whether Space goes between an area and a window.
    private var canSwitchMode = true
    private var continuation: CheckedContinuation<SelectionResult, Never>?
    private var panels: [SelectionPanel] = []
    private let screens: () -> [NSScreen]
    private var screenObserver: NSObjectProtocol?
    private var cursorPushed = false
    private var control = ControlPressTracker(controlDownAtStart: false)
    private(set) var controlDownAtEnd: Bool?
    private(set) var modifiersAtEnd: NSEvent.ModifierFlags?
    private let cancelKey: CancelKeyRegistering

    /// Full-length lines through the pointer before a drag. Off unless the
    /// user turns crosshair mode on (Settings → Screenshots), always or only
    /// while ⌘ is held; follows that setting live when `settings` is given.
    var showsGuideLines: Bool { crosshairMode == .enabled || crosshairMode == .command && commandDown }
    private var crosshairMode = CrosshairMode.disabled
    private var commandDown = false
    private var crosshairObserver: AnyCancellable?
    private var magnifierObserver: AnyCancellable?
    /// Settings → Screenshots → Show magnifier; needs the guide lines on.
    private(set) var showsMagnifier = false
    /// The displays shown as they were when the capture began.
    private(set) var frozen: [CGDirectDisplayID: CGImage] = [:]
    /// Recent pictures of the others, for the magnifier alone.
    private var recent: [CGDirectDisplayID: CGImage] = [:]

    init(screens: @escaping () -> [NSScreen] = { NSScreen.screens }, cancelKey: CancelKeyRegistering = EscapeHotKey(),
         settings: AppSettings? = nil) {
        self.screens = screens
        self.cancelKey = cancelKey
        // `@Published` sends the current value first, then each new one.
        crosshairObserver = settings?.$crosshairMode.sink { [weak self] mode in
            MainActor.assumeIsolated { self?.crosshairMode = mode }
        }
        magnifierObserver = settings?.$showMagnifier.sink { [weak self] shows in
            MainActor.assumeIsolated { self?.showsMagnifier = shows }
        }
        rebuildPanels()
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.screenParametersDidChange() }
        }
    }

    deinit {
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
    }

    // MARK: SelectionProviding

    func select(mode: SelectionMode) async -> SelectionResult {
        await select(mode: mode, canSwitch: true)
    }

    func selectArea() async -> SelectionResult {
        await select(mode: .area, canSwitch: false)
    }

    private func select(mode: SelectionMode, canSwitch: Bool) async -> SelectionResult {
        prepare(mode: mode)
        canSwitchMode = canSwitch
        onChoosing?(true)
        showPanels()
        return await withCheckedContinuation { continuation = $0 }
    }

    /// Puts an adjustable selection up and returns once it was finished,
    /// cancelled, or a window was picked instead.
    func adjust(_ rect: CGRect, displayID: CGDirectDisplayID, screenFrame: CGRect) async -> SelectionResult {
        prepare(mode: .area)
        var model = SelectionModel(screenFrame: screenFrame)
        model.beginAdjusting(rect, in: screenFrame)
        adjusted = model
        adjustedDisplayID = displayID
        showPanels()
        return await withCheckedContinuation { continuation = $0 }
    }

    private func prepare(mode: SelectionMode) {
        // A stale request (should not happen) is cancelled rather than leaked.
        resolve(.cancelled)
        self.mode = mode
        canSwitchMode = true
        adjusted = nil
        gesture = nil
        windows = nil
        highlightedWindow = nil
        drag = nil
        pointer = NSEvent.mouseLocation
        controlDownAtEnd = nil
        modifiersAtEnd = nil
        control = ControlPressTracker(controlDownAtStart: NSEvent.modifierFlags.contains(.control))
        commandDown = NSEvent.modifierFlags.contains(.command)
        // Esc cancels even if no panel of ours ends up with the keyboard.
        listenForCancel()
    }

    private func listenForCancel() {
        cancelKey.enable { [weak self] in
            MainActor.assumeIsolated { self?.cancel() }
        }
    }

    func setWindows(_ windows: [WindowInfo]) {
        self.windows = windows
        updateHighlight()
        redraw()
    }

    func freeze(_ images: [CGDirectDisplayID: CGImage]) {
        frozen = images
    }

    func showPixels(_ image: CGImage, of display: CGDirectDisplayID) {
        guard isSelecting else { return }
        recent[display] = image
        redraw()
    }

    /// The display's pixels for the magnifier: the frozen ones, else the
    /// latest that came.
    func pixels(for display: CGDirectDisplayID) -> CGImage? { frozen[display] ?? recent[display] }

    var isSelecting: Bool { continuation != nil }

    /// What the magnifier enlarges: the pointer, before and during the drag
    /// of an area with crosshair mode on; nil otherwise.
    var magnifierPoint: CGPoint? {
        guard showsMagnifier, showsGuideLines, isSelecting, mode == .area, !isAdjusting else { return nil }
        return pointer
    }

    var controlPressedSinceShown: Bool { control.isFreshPress }

    /// Where the guide lines cross: the pointer, while an area selection is
    /// waiting for its drag with crosshair mode on; nil otherwise. The lines
    /// go as soon as the drag begins.
    var guideLinePoint: CGPoint? {
        guard showsGuideLines, continuation != nil, mode == .area, drag == nil, adjusted == nil else { return nil }
        return pointer
    }

    func dismiss() {
        cancelKey.disable()
        for panel in panels {
            panel.orderOut(nil)
            panel.frozenView.image = nil
        }
        frozen = [:]
        recent = [:]
        popCursor()
        drag = nil
        adjusted = nil
        gesture = nil
        highlightedWindow = nil
        onChoosing?(false)
    }

    // MARK: Display changes

    /// A display was added, removed or rearranged: the panels no longer match
    /// the screens, so any selection in progress is cancelled.
    func screenParametersDidChange() {
        let wasShowing = continuation != nil
        resolve(.cancelled)
        if wasShowing { dismiss() }
        rebuildPanels()
    }

    // MARK: Input, called by the views (and by tests)

    func cancel() {
        resolve(.cancelled)
    }

    func toggleMode() {
        guard continuation != nil, canSwitchMode, drag == nil, gesture == nil else { return }
        mode = (mode == .area) ? .window : .area
        updateHighlight()
        redraw()
        if isAdjusting { onAdjusted?() }
    }

    // MARK: Adjusting

    var isAdjusting: Bool { adjusted != nil }

    /// Ends an adjustable selection with the area it covers now.
    /// `controlDown` is Control as the event that ended it reported it.
    func finishAdjusting(controlDown: Bool? = nil, modifiers: NSEvent.ModifierFlags? = nil) {
        guard gesture == nil, let adjusted, let rect = adjusted.rect else { return }
        if let controlDown { control.update(controlDown: controlDown) }
        controlDownAtEnd = controlDown
        modifiersAtEnd = modifiers
        resolve(.area(rect: rect, displayID: adjustedDisplayID, screenFrame: adjusted.screenFrame))
    }

    /// Gives the keyboard back to the overlay, after typing in a panel.
    func takeKeyboard() {
        let panel = panels.first { $0.screenRef.displayID == adjustedDisplayID } ?? panels.first
        if let panel { ScreenPresence.makeKey(panel) }
    }

    /// Puts the overlay below the level menus open at, with Esc given back
    /// to them, and up again.
    func stepBehindMenus(_ behind: Bool) {
        guard continuation != nil else { return }
        let level = behind ? NSWindow.Level(rawValue: NSWindow.Level.popUpMenu.rawValue - 2) : SelectionPanel.usualLevel
        for panel in panels { panel.level = level }
        if behind {
            cancelKey.disable()
        } else {
            listenForCancel()
        }
    }

    /// Whether the overlay is off the screen for a while.
    private(set) var isAside = false

    /// Takes the overlay off the screen with its selection kept, and Esc and
    /// the pointer given back; then puts it up again.
    func stepAside(_ aside: Bool) {
        guard continuation != nil, aside != isAside else { return }
        isAside = aside
        if aside {
            cancelKey.disable()
            for panel in panels { panel.orderOut(nil) }
            popCursor()
        } else {
            listenForCancel()
            showPanels()
        }
    }

    /// Changes the selection from outside the overlay (the size panel).
    func updateAdjusted(_ change: (inout SelectionModel) -> Void) {
        guard continuation != nil, gesture == nil, var model = adjusted else { return }
        change(&model)
        adjusted = model
        redraw()
        onAdjusted?()
    }

    /// An arrow key: one point, ten with Shift; with Option the size changes
    /// and the top left corner stays. `dy` is up.
    func arrowKey(dx: CGFloat, dy: CGFloat, shift: Bool, option: Bool) {
        guard mode == .area else { return }
        let step: CGFloat = shift ? 10 : 1
        updateAdjusted { model in
            if option {
                model.grow(by: CGSize(width: dx * step, height: -dy * step))
            } else {
                model.move(by: CGSize(width: dx * step, height: dy * step))
            }
        }
    }

    /// What is under a point while adjusting; decides the pointer.
    enum Place: Equatable { case handle(SelectionHandle), inside, outside, panel }

    func place(of p: CGPoint) -> Place {
        if panelFrames().contains(where: { $0.contains(p) }) { return .panel }
        guard let adjusted else { return .outside }
        if let handle = adjusted.handle(at: p, tolerance: ChromeDrawing.selectionHandleReach) { return .handle(handle) }
        return adjusted.rect?.contains(p) == true ? .inside : .outside
    }

    /// The pointer to show: during a drag, that of what is being dragged.
    var currentPlace: Place {
        switch gesture {
        case .move: .inside
        case let .resize(handle, _, _): .handle(handle)
        case .draw: .outside
        case nil: place(of: pointer ?? .zero)
        }
    }

    private func beginGesture(at p: CGPoint, screenFrame: CGRect, displayID: CGDirectDisplayID, on model: SelectionModel) {
        // Another display's own points can touch this one's edge: only a
        // press on the selection's display adjusts it.
        if displayID == adjustedDisplayID, let rect = model.rect {
            switch place(of: p) {
            case .handle(let handle):
                let at = handle.point(on: rect)
                gesture = .resize(handle, grab: CGSize(width: at.x - p.x, height: at.y - p.y), base: model)
                return
            case .inside:
                gesture = .move(from: p, base: model)
                return
            case .outside, .panel: break
            }
        }
        gesture = .draw(base: model, displayID: adjustedDisplayID)
        var drawn = SelectionModel(screenFrame: screenFrame)
        drawn.aspect = model.aspect
        drawn.begin(at: CGPoint(x: p.x.rounded(), y: p.y.rounded()))
        adjusted = drawn
        adjustedDisplayID = displayID
    }

    private func continueGesture(to p: CGPoint) {
        switch gesture {
        case nil: return
        case let .move(from, base):
            var model = base
            model.move(by: CGSize(width: p.x - from.x, height: p.y - from.y))
            adjusted = model
        case let .resize(handle, grab, base):
            var model = base
            model.resize(handle, to: CGPoint(x: p.x + grab.width, y: p.y + grab.height))
            adjusted = model
        case .draw:
            adjusted?.drag(to: CGPoint(x: p.x.rounded(), y: p.y.rounded()))
        }
        onAdjusted?()
    }

    private func endGesture() {
        if case let .draw(base, displayID) = gesture {
            if var drawn = adjusted, let rect = drawn.end() {
                drawn.beginAdjusting(rect, in: drawn.screenFrame)
                adjusted = drawn
            } else {
                adjusted = base
                adjustedDisplayID = displayID
            }
        }
        gesture = nil
        redraw()
        onAdjusted?()
    }

    /// The modifier keys changed while the overlay has the keyboard.
    func modifiersChanged(controlDown: Bool, commandDown: Bool? = nil) {
        control.update(controlDown: controlDown)
        if let commandDown, commandDown != self.commandDown {
            self.commandDown = commandDown
            redraw()
        }
    }

    /// `commandDown` is ⌘ as the event reported it: the overlay may not have
    /// the keyboard, and then no change of the modifiers reaches it.
    func mouseMoved(to p: CGPoint, commandDown: Bool? = nil) {
        if let commandDown { self.commandDown = commandDown }
        pointer = p
        updateHighlight()
        redraw()
    }

    /// `controlDown` is Control as the event reported it, when known;
    /// `modifiers` every modifier of that event.
    func mouseDown(at p: CGPoint, screenFrame: CGRect, displayID: CGDirectDisplayID, controlDown: Bool? = nil,
                   modifiers: NSEvent.ModifierFlags? = nil) {
        guard continuation != nil else { return }
        pointer = p
        if let controlDown { control.update(controlDown: controlDown) }
        switch mode {
        case .area:
            if let adjusted {
                beginGesture(at: p, screenFrame: screenFrame, displayID: displayID, on: adjusted)
                break
            }
            var model = SelectionModel(screenFrame: screenFrame)
            model.begin(at: p)
            drag = model
            dragDisplayID = displayID
        case .window:
            // Until the window list has arrived there is nothing to pick.
            guard let windows, let window = WindowPicker.window(at: p, in: windows) else { return }
            controlDownAtEnd = controlDown
            modifiersAtEnd = modifiers
            resolve(.window(window))
        }
        redraw()
    }

    func mouseDragged(to p: CGPoint) {
        pointer = p
        drag?.drag(to: p)
        continueGesture(to: p)
        redraw()
    }

    /// `controlDown` is Control as the mouse-up reported it, when known.
    func mouseUp(controlDown: Bool? = nil, modifiers: NSEvent.ModifierFlags? = nil) {
        if gesture != nil {
            if let controlDown { control.update(controlDown: controlDown) }
            return endGesture()
        }
        guard mode == .area, var model = drag else { return }
        drag = nil
        if let controlDown { control.update(controlDown: controlDown) }
        if let rect = model.end() {
            controlDownAtEnd = controlDown
            modifiersAtEnd = modifiers
            resolve(.area(rect: rect, displayID: dragDisplayID, screenFrame: model.screenFrame))
        } else {
            resolve(.cancelled)
        }
    }

    // MARK: Private

    /// Resumes the pending `select` once; later calls do nothing.
    private func resolve(_ result: SelectionResult) {
        guard let continuation else { return }
        self.continuation = nil
        isAside = false
        // The selection is over: give Esc back to every other app at once.
        cancelKey.disable()
        continuation.resume(returning: result)
    }

    private func updateHighlight() {
        guard mode == .window, let windows, let pointer else {
            highlightedWindow = nil
            return
        }
        highlightedWindow = WindowPicker.window(at: pointer, in: windows)
    }

    private func rebuildPanels() {
        for panel in panels { panel.orderOut(nil) }
        panels = screens().map { SelectionPanel(screen: $0, controller: self) }
    }

    private func showPanels() {
        guard !panels.isEmpty else { return }
        let pointer = NSEvent.mouseLocation
        for panel in panels {
            panel.syncFrameToScreen()
            panel.level = SelectionPanel.usualLevel
            panel.frozenView.image = panel.screenRef.displayID.flatMap { frozen[$0] }
            ScreenPresence.orderFront(panel)
        }
        // The panel under the pointer takes the keyboard (Esc, Space) without
        // activating the app.
        let keyPanel = panels.first { NSMouseInRect(pointer, $0.frame, false) } ?? panels[0]
        ScreenPresence.makeKey(keyPanel)
        if !cursorPushed {
            SelectionCursor.cursor().push()
            cursorPushed = true
        }
        redraw()
    }

    private func popCursor() {
        guard cursorPushed else { return }
        NSCursor.pop()
        cursorPushed = false
    }

    private func redraw() {
        for panel in panels { panel.selectionView.needsDisplay = true }
        if isAdjusting { for panel in panels { panel.selectionView.updateCursor() } }
    }
}
