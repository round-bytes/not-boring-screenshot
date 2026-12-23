import AppKit

/// What someone chose to record, and where it is on the screen.
struct RecordingChoice {
    let target: RecordingTarget
    let area: ChosenArea
}

/// Asks what to record: the adjustable selection with the record bar and the
/// size panel, or a window.
@MainActor
final class RecordChooser {
    private let overlay: SelectionOverlayController
    private let shortcuts: RecordingShortcutStore
    private(set) lazy var bar = RecordBar()
    private(set) lazy var panels = makePanels()
    /// The display a window is on.
    private let windowDisplay: (CGRect) -> (id: CGDirectDisplayID, frame: CGRect)?

    init(overlay: SelectionOverlayController, shortcuts: RecordingShortcutStore,
         windowDisplay: @escaping (CGRect) -> (id: CGDirectDisplayID, frame: CGRect)? = CaptureCoordinator.displayContaining) {
        self.overlay = overlay
        self.shortcuts = shortcuts
        self.windowDisplay = windowDisplay
    }

    /// nil when the user left. The overlay stays up; the caller takes it down.
    func choose(from area: ChosenArea) async -> RecordingChoice? {
        bar.record.showKey(shortcuts.shortcut(for: .startVideo)?.displayString)
        bar.window.showKey(shortcuts.shortcut(for: .selectWindow)?.displayString)
        let (result, _) = await panels.choose(from: area.rect, displayID: area.displayID, screenFrame: area.screenFrame)
        switch result {
        case .cancelled: return nil
        case .window(let window):
            let display = windowDisplay(window.frame) ?? (area.displayID, area.screenFrame)
            return RecordingChoice(target: .window(window), area: (window.frame, display.id, display.frame))
        case let .area(rect, displayID, screenFrame):
            let isWhole = rect == screenFrame
            return RecordingChoice(target: isWhole ? .display(displayID) : .area(rect: rect, displayID: displayID), area: (rect, displayID, screenFrame))
        }
    }

    private func makePanels() -> SelectionPanels {
        let panels = SelectionPanels(overlay: overlay, leading: bar)
        bar.record.onPress = { [weak self] in self?.start() }
        bar.window.onPress = { [weak self] in self?.switchToWindows() }
        panels.onKey = { [weak self] in self?.handle($0) ?? false }
        return panels
    }

    private func start() {
        panels.sizePanel.endEditing()
        overlay.finishAdjusting()
    }

    /// To picking a window, and back.
    private func switchToWindows() {
        panels.sizePanel.endEditing()
        overlay.toggleMode()
    }

    private func handle(_ event: NSEvent) -> Bool {
        switch shortcuts.command(matching: event) {
        case .selectWindow: switchToWindows()
        case .startVideo: if overlay.mode == .area { start() }
        // Space does nothing here but what it was set to do.
        case nil: return event.keyCode == 49
        }
        return true
    }
}
