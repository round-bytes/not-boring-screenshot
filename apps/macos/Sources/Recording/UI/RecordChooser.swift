import AppKit

/// What someone chose to record, and where it is on the screen.
struct RecordingChoice {
    let target: RecordingTarget
    let area: ChosenArea
    /// `.video` or `.gif`.
    let media: MediaType
}

/// Asks what to record: the adjustable selection with the record bar and the
/// size panel, or a window.
@MainActor
final class RecordChooser {
    private let overlay: SelectionOverlayController
    private let settings: AppSettings
    private let shortcuts: RecordingShortcutStore
    private let inputs: RecordingInputs
    let access: RecordingAccess
    /// What the chosen area is recorded as.
    private var media: MediaType = .video
    /// A part of the recording stays off.
    var onRefused: ((RecordingPermission, RecordingAccess.Refusal) -> Void)?
    private(set) lazy var bar = RecordBar()
    private(set) lazy var panels = makePanels()
    /// The display a window is on.
    private let windowDisplay: (CGRect) -> (id: CGDirectDisplayID, frame: CGRect)?

    init(overlay: SelectionOverlayController, settings: AppSettings, shortcuts: RecordingShortcutStore, inputs: RecordingInputs,
         access: RecordingAccess? = nil,
         windowDisplay: @escaping (CGRect) -> (id: CGDirectDisplayID, frame: CGRect)? = CaptureCoordinator.displayContaining) {
        self.overlay = overlay
        self.settings = settings
        self.shortcuts = shortcuts
        self.inputs = inputs
        self.access = access ?? RecordingAccess(inputs)
        self.windowDisplay = windowDisplay
    }

    /// nil when the user left. The overlay stays up; the caller takes it down.
    func choose(from area: ChosenArea) async -> RecordingChoice? {
        media = .video
        for (button, command) in [(bar.record, RecordingCommand.startVideo), (bar.recordGIF, .startGIF), (bar.window, .selectWindow)] {
            button.showKey(shortcuts.shortcut(for: command)?.displayString)
        }
        bar.window.toolTip = "\(bar.window.toolTip ?? "")\nHold ⌥ and click a window to record a GIF of it."
        for (setting, toggle) in toggles { toggle.isOn = settings[keyPath: setting] }
        // Not allowed any more. The question comes only from turning it on.
        for part in RecordingPermission.allCases where settings[keyPath: part.setting] {
            if let refusal = access.refusal(of: part) { turnOn(part, refusal) }
        }
        let (result, _) = await panels.choose(from: area.rect, displayID: area.displayID, screenFrame: area.screenFrame)
        switch result {
        case .cancelled: return nil
        case .window(let window):
            let display = windowDisplay(window.frame) ?? (area.displayID, area.screenFrame)
            return RecordingChoice(target: .window(window), area: (window.frame, display.id, display.frame),
                                   media: overlay.modifiersAtEnd?.contains(.option) == true ? .gif : .video)
        case let .area(rect, displayID, screenFrame):
            let isWhole = rect == screenFrame
            return RecordingChoice(target: isWhole ? .display(displayID) : .area(rect: rect, displayID: displayID), area: (rect, displayID, screenFrame),
                                   media: media)
        }
    }

    private func makePanels() -> SelectionPanels {
        let panels = SelectionPanels(overlay: overlay, leading: bar)
        bar.record.onPress = { [weak self] in self?.start(.video) }
        bar.recordGIF.onPress = { [weak self] in self?.start(.gif) }
        bar.window.onPress = { [weak self] in self?.switchToWindows() }
        for (setting, toggle) in toggles { toggle.onPress = { [weak self] in self?.pressed(setting) } }
        bar.devices.makeMenu = { [weak self] in self?.microphoneMenu() ?? NSMenu() }
        bar.cameras.makeMenu = { [weak self] in self?.cameraMenu() ?? NSMenu() }
        for menu in [bar.devices, bar.cameras] { menu.aroundMenu = { [weak panels] in panels?.openMenu($0) } }
        panels.onKey = { [weak self] in self?.handle($0) ?? false }
        return panels
    }

    /// Records the chosen area. A window is started by the click on it.
    private func start(_ media: MediaType) {
        guard overlay.mode == .area else { return }
        self.media = media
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
        case .startVideo: start(.video)
        case .startGIF: start(.gif)
        // Space does nothing here but what it was set to do.
        case nil: return event.keyCode == 49
        }
        return true
    }

    // MARK: What goes into the recording

    private typealias Setting = ReferenceWritableKeyPath<AppSettings, Bool>

    private var toggles: [(Setting, SymbolToggle)] {
        [(\.recordMicrophone, bar.microphone), (\.recordComputerAudio, bar.computerAudio), (\.showCamera, bar.camera),
         (\.showCursorInRecordings, bar.cursor), (\.highlightClicks, bar.clicks), (\.showKeystrokes, bar.keystrokes)]
    }

    private func set(_ setting: Setting, _ isOn: Bool) {
        settings[keyPath: setting] = isOn
        toggles.first { $0.0 == setting }?.1.isOn = isOn
    }

    private func pressed(_ setting: Setting) {
        guard !settings[keyPath: setting] else { return set(setting, false) }
        guard let part = RecordingPermission.allCases.first(where: { $0.setting == setting }) else { return set(setting, true) }
        guard access.needsToAsk(part) else { return turnOn(part, access.refusal(of: part)) }
        Task {
            var refusal: RecordingAccess.Refusal?
            await panels.stepAside {
                refusal = await access.ask(part)
                // The question is still on the screen. The choice ends, and
                // leaves it visible.
                if refusal == .asking { overlay.cancel() }
            }
            turnOn(part, refusal)
        }
    }

    /// Off again at once when macOS does not allow it, and the user is told.
    private func turnOn(_ part: RecordingPermission, _ refusal: RecordingAccess.Refusal?) {
        set(part.setting, refusal == nil)
        if let refusal { onRefused?(part, refusal) }
    }

    // MARK: Menus

    private func microphoneMenu() -> NSMenu {
        // Choosing one is also asking for it.
        deviceMenu(inputs.microphones.devices(), chosen: settings.microphoneDeviceID, none: "No Microphone Connected") { [weak self] in
            self?.settings.microphoneDeviceID = $0
            if self?.settings.recordMicrophone == false { self?.pressed(\.recordMicrophone) }
        }
    }

    private func cameraMenu() -> NSMenu {
        let devices = inputs.cameras.devices()
        let menu = deviceMenu(devices, chosen: settings.cameraDeviceID, none: "No Camera Connected") { [weak self] in
            self?.settings.cameraDeviceID = $0
            if self?.settings.showCamera == false { self?.pressed(\.showCamera) }
        }
        guard !devices.isEmpty else { return menu }
        menu.addItem(.separator())
        menu.addItem(.sectionHeader(title: "Size"))
        for size in CameraSize.allCases {
            menu.addItem(ActionMenuItem(title: size.title, checked: size == settings.cameraSize) { [weak self] in self?.settings.cameraSize = size })
        }
        return menu
    }

    private func deviceMenu(_ devices: [InputDevice], chosen id: String?, none: String, use: @escaping (String?) -> Void) -> NSMenu {
        let menu = NSMenu()
        guard !devices.isEmpty else {
            menu.autoenablesItems = false
            let item = NSMenuItem(title: none, action: nil, keyEquivalent: "")
            item.isEnabled = false
            menu.addItem(item)
            return menu
        }
        // The check is on what will be used: one that is unplugged is not.
        let chosen = devices.first { $0.id == id }
        menu.addItem(ActionMenuItem(title: "System Default", checked: chosen == nil) { use(nil) })
        menu.addItem(.separator())
        for device in devices { menu.addItem(ActionMenuItem(title: device.name, checked: device == chosen) { use(device.id) }) }
        return menu
    }
}
