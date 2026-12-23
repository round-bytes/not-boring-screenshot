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
    private let settings: AppSettings
    private let shortcuts: RecordingShortcutStore
    private let microphones: MicrophoneProviding
    private let access: MicrophoneAccess
    /// The microphone stays off: macOS does not allow it.
    var onMicrophoneRefused: (() -> Void)?
    /// Whether turning the microphone on would bring up the system's
    /// question, rather than being refused.
    var canAskForMicrophone: Bool { access.needsToAsk }
    private(set) lazy var bar = RecordBar()
    private(set) lazy var panels = makePanels()
    /// The display a window is on.
    private let windowDisplay: (CGRect) -> (id: CGDirectDisplayID, frame: CGRect)?

    init(overlay: SelectionOverlayController, settings: AppSettings, shortcuts: RecordingShortcutStore, microphones: MicrophoneProviding,
         windowDisplay: @escaping (CGRect) -> (id: CGDirectDisplayID, frame: CGRect)? = CaptureCoordinator.displayContaining) {
        self.overlay = overlay
        self.settings = settings
        self.shortcuts = shortcuts
        self.microphones = microphones
        access = MicrophoneAccess(microphones)
        self.windowDisplay = windowDisplay
    }

    /// nil when the user left. The overlay stays up; the caller takes it down.
    func choose(from area: ChosenArea) async -> RecordingChoice? {
        bar.record.showKey(shortcuts.shortcut(for: .startVideo)?.displayString)
        bar.window.showKey(shortcuts.shortcut(for: .selectWindow)?.displayString)
        bar.computerAudio.isOn = settings.recordComputerAudio
        bar.microphone.isOn = settings.recordMicrophone
        // Not allowed any more. The question comes only from turning it on.
        if settings.recordMicrophone && !access.isAllowed { turnMicrophoneOn() }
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
        bar.microphone.onPress = { [weak self] in self?.toggleMicrophone() }
        bar.computerAudio.onPress = { [weak self] in self?.toggleComputerAudio() }
        bar.devices.makeMenu = { [weak self] in self?.deviceMenu() ?? NSMenu() }
        bar.devices.aroundMenu = { [weak panels] in panels?.openMenu($0) }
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

    // MARK: Sound

    private func toggleComputerAudio() {
        settings.recordComputerAudio.toggle()
        bar.computerAudio.isOn = settings.recordComputerAudio
    }

    private func toggleMicrophone() {
        guard !settings.recordMicrophone else { return setMicrophone(false) }
        guard access.needsToAsk else { return turnMicrophoneOn() }
        Task {
            await panels.stepAside { await access.ask() }
            turnMicrophoneOn()
        }
    }

    /// Off again at once when macOS does not allow it, and the user is told.
    private func turnMicrophoneOn() {
        setMicrophone(access.isAllowed)
        if !access.isAllowed { onMicrophoneRefused?() }
    }

    private func setMicrophone(_ isOn: Bool) {
        settings.recordMicrophone = isOn
        bar.microphone.isOn = isOn
    }

    private func deviceMenu() -> NSMenu {
        let menu = NSMenu(), devices = microphones.devices()
        guard !devices.isEmpty else {
            menu.autoenablesItems = false
            let none = NSMenuItem(title: "No Microphone Connected", action: nil, keyEquivalent: "")
            none.isEnabled = false
            menu.addItem(none)
            return menu
        }
        // The check is on what will be used: one that is unplugged is not.
        let chosen = devices.first { $0.id == settings.microphoneDeviceID }
        menu.addItem(ActionMenuItem(title: "System Default", checked: chosen == nil) { [weak self] in self?.use(nil) })
        menu.addItem(.separator())
        for device in devices {
            menu.addItem(ActionMenuItem(title: device.name, checked: device == chosen) { [weak self] in self?.use(device) })
        }
        return menu
    }

    /// Choosing a microphone is also asking for it.
    private func use(_ device: AudioDevice?) {
        settings.microphoneDeviceID = device?.id
        if !settings.recordMicrophone { toggleMicrophone() }
    }
}
