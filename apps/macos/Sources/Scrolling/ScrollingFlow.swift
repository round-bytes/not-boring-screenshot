import AppKit
import Combine

/// A scrolling capture as the user sees it: choosing the area, then the panel
/// and the picture so far while its content is scrolled.
@MainActor
final class ScrollingFlow: ScrollingCapturing {
    let session: ScrollingSession
    let stage: ScrollingStage
    /// Beside the area while it is being chosen.
    let start = ScrollingPanel.start()
    let help = ScrollingHelpPanel()
    /// How it is done; its last button begins again. Nil in tests.
    private let guide: ScrollingGuiding?
    private(set) lazy var panels = makePanels()
    let autoScroll: AutoScrollSwitch
    private(set) lazy var scroller = makeScroller()
    private let scrolls: ScrollSending
    private let pointer: () -> CGPoint
    /// Whether a window of ours is what is under the pointer there.
    private let isCovered: @MainActor (CGPoint) -> Bool
    private let now: () -> TimeInterval
    private let overlay: SelectionOverlayController
    private let shortcuts: ScrollingShortcutStore
    private let keys: SessionKeys
    private let later: Later.Runner
    private let mayStart: () -> Bool
    /// From choosing the area until the picture is there.
    private(set) var isActive = false
    /// Tells a hint that lasts from one that came back.
    private var hints = 0
    /// The hint that was shown last, or would be if the scroller had nothing
    /// to say.
    private var told = ScrollingHint.scroll
    private var observers: Set<AnyCancellable> = []

    /// `mayStart` is asked before anything shows; `scrolls` is asked for
    /// nothing while Auto-Scroll is off.
    init(session: ScrollingSession, overlay: SelectionOverlayController, shortcuts: ScrollingShortcutStore, autoScroll: AutoScrollSwitch,
         scrolls: ScrollSending, keys: SessionKeys? = nil, stage: ScrollingStage? = nil, pointer: @escaping () -> CGPoint = { NSEvent.mouseLocation },
         isCovered: @escaping @MainActor (CGPoint) -> Bool = { ScreenPresence.isOurs(at: $0) },
         now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }, later: @escaping Later.Runner = Later.onMain,
         guide: ScrollingGuiding? = nil, mayStart: @escaping () -> Bool = { true }) {
        self.guide = guide
        self.session = session
        self.autoScroll = autoScroll
        self.scrolls = scrolls
        self.pointer = pointer
        self.isCovered = isCovered
        self.now = now
        self.overlay = overlay
        self.shortcuts = shortcuts
        self.keys = keys ?? SessionKeys()
        self.stage = stage ?? ScrollingStage()
        self.later = later
        self.mayStart = mayStart
        // `@Published` sends each value before the session has it.
        session.$state.dropFirst().sink { [weak self] state in
            MainActor.assumeIsolated { if state == .finishing { self?.leave() } }
        }.store(in: &observers)
        session.$hint.dropFirst().sink { [weak self] hint in MainActor.assumeIsolated { self?.show(hint) } }.store(in: &observers)
        session.onPush = { [weak self] in self?.scroller.pushed($0) }
        autoScroll.onChange = { [weak self] in self?.showSwitch() }
        autoScroll.aside = { [weak self] in await self?.panels.stepAside(for: $0) }
        autoScroll.leave = { [weak self] in self?.overlay.cancel() }
        session.$length.dropFirst().sink { [weak self] length in MainActor.assumeIsolated { self?.stage.controls?.length = length } }.store(in: &observers)
        session.$preview.dropFirst().sink { [weak self] preview in
            MainActor.assumeIsolated { if let preview { self?.stage.show(preview) } }
        }.store(in: &observers)
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification).sink { [weak self] _ in
            MainActor.assumeIsolated { self?.stage.screensChanged() }
        }.store(in: &observers)
    }

    func capture(from area: ChosenArea?, on display: (id: CGDirectDisplayID, frame: CGRect)) async throws
        -> (image: CapturedImage, displayID: CGDirectDisplayID)? {
        guard mayStart() else {
            overlay.dismiss()
            return nil
        }
        // The first time it says how. It does not wait for the window: other
        // captures can be taken while that is open.
        if area == nil, let guide {
            guard guide.wasShown else {
                overlay.dismiss()
                guide.show()
                return nil
            }
            guide.close()
        }
        isActive = true
        defer { isActive = false }
        autoScroll.check()
        let chosen = if let area { area } else { await choose(on: display) }
        guard let area = chosen else {
            overlay.dismiss()
            return nil
        }
        let key = shortcuts.shortcut(for: .startStop)
        // Up before the overlay goes, so the screen does not flash.
        stage.open(around: area, key: key?.displayString, onDone: { [session] in session.done() }, onCancel: { [session] in session.cancel() })
        // The overlay gives up Esc before it is taken again.
        overlay.dismiss()
        if autoScroll.isOn { scroller.start() }
        keys.hold(startStop: key, onStartStop: { [session] in session.done() }, onEscape: { [session] in session.cancel() })
        defer { leave() }
        return try await session.capture(area.rect, on: area.displayID).map { ($0, area.displayID) }
    }

    /// The keys belong to the app beneath again, and nothing is over it.
    private func leave() {
        hints += 1
        keys.release()
        stage.clear()
        scroller.stop()
    }

    // MARK: While it goes on

    private func show(_ hint: ScrollingHint) {
        hints += 1
        if hint == .stuck { scroller.stop() }
        guard hint.isPassing else { return tell(hint) }
        later(0.3) { [weak self, hints] in
            MainActor.assumeIsolated { if self?.hints == hints { self?.tell(hint) } }
        }
    }

    private func tell(_ hint: ScrollingHint) {
        told = hint
        showLine()
    }

    /// The scroller's own line comes first while all is well, and when it is
    /// about to find its place again by itself.
    private func showLine() {
        let isItsOwn = told == .scroll || told.isPassing && scroller.isGoingOn
        stage.controls?.text = isItsOwn ? scroller.state.line ?? told.line : told.line
    }

    private func makeScroller() -> AutoScroller {
        let scroller = AutoScroller(scrolls, place: { [weak self] in self?.place ?? .init(area: .zero, isUnderPointer: false, axis: nil) }, now: now, later: later)
        scroller.onState = { [weak self] _ in self?.showLine() }
        return scroller
    }

    private var place: AutoScroller.Place {
        let area = stage.area.rect, pointer = pointer()
        return .init(area: area, isUnderPointer: area.contains(pointer) && !isCovered(pointer), axis: session.preview?.axis)
    }

    // MARK: Choosing the area

    /// nil when the user left. The overlay stays up; the caller takes it down.
    private func choose(on display: (id: CGDirectDisplayID, frame: CGRect)) async -> ChosenArea? {
        start.key = shortcuts.shortcut(for: .startStop)?.displayString
        showSwitch()
        let (result, _) = await panels.choose(from: SelectionModel.defaultRect(in: display.frame), displayID: display.id, screenFrame: display.frame)
        guard case let .area(rect, displayID, screenFrame) = result else { return nil }
        return (rect, displayID, screenFrame)
    }

    private func showSwitch() { start.autoScroll?.isOn = autoScroll.isOn }

    private func makePanels() -> SelectionPanels {
        let panels = SelectionPanels(overlay: overlay, alone: start, corner: help)
        start.action.onPress = { [weak self] in self?.finishChoosing() }
        help.button.onPress = { [weak self] in
            self?.overlay.cancel()
            self?.guide?.show()
        }
        start.autoScroll?.onPress = { [weak self] in self?.autoScroll.press() }
        panels.onKey = { [weak self] event in
            if self?.shortcuts.command(matching: event) == .startStop {
                self?.finishChoosing()
                return true
            }
            // Space would go to picking a window.
            return event.keyCode == 49
        }
        return panels
    }

    private func finishChoosing() {
        panels.endEditing()
        overlay.finishAdjusting()
    }
}
