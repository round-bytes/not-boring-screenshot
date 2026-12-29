import AppKit

/// What the app puts into the picture of a recording: rings round the clicks,
/// the keys pressed, and the camera.
@MainActor
final class InPicture {
    private(set) var rings: ClickRingsPanel?
    private(set) var keystrokes: KeystrokesPanel?
    private(set) var camera: CameraBubblePanel?
    private let inputs: RecordingInputs
    private let settings: AppSettings
    private let notices: NoticePresenting
    /// The camera in use, and its start.
    private var filming: (id: UUID, camera: CameraFilming, start: Task<Void, Never>)?

    init(inputs: RecordingInputs, settings: AppSettings, notices: NoticePresenting) {
        (self.inputs, self.settings, self.notices) = (inputs, settings, notices)
    }

    /// The lowest first.
    var panels: [CapturePanel] { [camera, keystrokes, rings].compactMap { $0 } }

    /// Puts what the user wants to see of it in `area` (global points).
    func show(in area: CGRect) {
        clear()
        if settings.showCamera { showCamera(in: area) }
        if settings.showKeystrokes { showKeystrokes(in: area) }
        if settings.highlightClicks {
            let rings = ClickRingsPanel(area: area, style: settings.clickStyle)
            self.rings = rings
            inputs.clicks.start { [weak rings] in rings?.click(at: $0) }
        }
        panels.forEach(ScreenPresence.orderFront)
    }

    /// Returns when the camera sees something, or when it cannot be used.
    func ready() async { await filming?.start.value }

    /// Presenter Overlay puts the presenter into the picture itself: ours
    /// would be there twice.
    func presenterOverlay(_ isOn: Bool) {
        guard let camera else { return }
        if isOn { camera.orderOut(nil) } else { ScreenPresence.orderFront(camera) }
    }

    /// What is being recorded moved.
    func move(to area: CGRect) {
        camera?.move(to: area)
        keystrokes?.move(to: area)
        rings?.place(area)
    }

    func clear() {
        inputs.clicks.stop()
        inputs.keys.stop()
        panels.forEach { $0.fadeOut() }
        (rings, keystrokes) = (nil, nil)
        removeCamera()
    }

    private func showKeystrokes(in area: CGRect) {
        let panel = KeystrokesPanel(area: area, style: settings.keystrokeStyle)
        guard inputs.keys.start({ [weak panel] in panel?.pressed($0) }) else {
            // Allowed a moment ago, and in force from the next launch.
            return tell(String(localized: .permissionKeystrokes), String(localized: .recordingKeystrokesNeedRelaunch), .keystrokesOff)
        }
        keystrokes = panel
    }

    // MARK: Camera

    private func showCamera(in area: CGRect) {
        let id = UUID()
        let camera = inputs.cameras.camera(settings.cameraDeviceID) { [weak self] in
            Task { @MainActor in self?.cameraEnded(id, String(localized: .recordingCameraDisconnected)) }
        }
        self.camera = CameraBubblePanel(picture: camera.picture, size: settings.cameraSize, shape: settings.cameraShape, area: area)
        filming = (id, camera, Task { [weak self] in
            do {
                try await camera.start()
            } catch {
                self?.cameraEnded(id, String(localized: .recordingCameraFailed(error: error.localizedDescription)))
            }
        })
    }

    /// The recording goes on without the camera `id`, if it is still in use.
    private func cameraEnded(_ id: UUID, _ detail: String) {
        guard filming?.id == id else { return }
        camera?.fadeOut()
        removeCamera()
        tell(String(localized: .permissionCamera), detail, .cameraOff)
    }

    private func removeCamera() {
        self.camera = nil
        guard let (_, camera, start) = filming else { return }
        filming = nil
        Task {
            // One that is still starting cannot be stopped yet.
            await start.value
            await camera.stop()
        }
    }

    private func tell(_ title: String, _ detail: String, _ role: Icon.Role) {
        notices.show(Notice(title: title, detail: detail, role: role, seconds: Notice.long, lines: 4))
    }
}
