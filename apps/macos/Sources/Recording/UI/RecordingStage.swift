import AppKit

/// A display as the panels round a recording need it.
struct StageScreen: Equatable {
    let id: CGDirectDisplayID
    let frame: CGRect
    /// Free of the menu bar and the Dock.
    let visibleFrame: CGRect

    @MainActor
    static var connected: [StageScreen] {
        NSScreen.screens.compactMap { screen in
            screen.displayID.map { StageScreen(id: $0, frame: screen.frame, visibleFrame: screen.visibleFrame) }
        }
    }
}

/// What is on the screen round a recording in progress: the dimming and the
/// controls. None of it is in the recording.
@MainActor
final class RecordingStage {
    private(set) var dims: [DimPanel] = []
    private(set) var controls: RecordingControlsPanel?
    var onControl: ((RecordingControl) -> Void)?
    private let screens: @MainActor () -> [StageScreen]
    /// What they are round.
    private(set) var area: ChosenArea = (.zero, 0, .zero)

    init(screens: @escaping @MainActor () -> [StageScreen] = { StageScreen.connected }) {
        self.screens = screens
    }

    var panels: [CapturePanel] { dims + [controls].compactMap { $0 } }

    /// Dims everything but `area`.
    func dim(around area: ChosenArea) {
        self.area = area
        dims.forEach { $0.orderOut(nil) }
        dims = screens().map { DimPanel(screenFrame: $0.frame) }
        for dim in dims {
            dim.hole = area.rect
            ScreenPresence.orderFront(dim)
        }
    }

    func showControls(beside area: ChosenArea) {
        self.area = area
        guard controls == nil else { return placeControls() }
        let panel = RecordingControlsPanel()
        panel.onControl = { [weak self] in self?.onControl?($0) }
        controls = panel
        placeControls()
        ScreenPresence.orderFront(panel)
    }

    /// What is being recorded moved or changed its size.
    func move(to area: ChosenArea) {
        self.area = area
        dims.forEach { $0.hole = area.rect }
        placeControls()
    }

    func show(_ state: RecordingState, elapsed: TimeInterval) {
        guard let controls else { return }
        controls.show(state, elapsed: elapsed)
        // The time got a digit longer.
        if controls.size != controls.frame.size { placeControls() }
    }

    func clear() {
        panels.forEach { $0.fadeOut() }
        dims = []
        controls = nil
    }

    /// Where `area` is now that the displays were rearranged: at the same
    /// place on its own. nil when that one is gone.
    func rearranged(_ area: ChosenArea) -> ChosenArea? {
        guard let screen = screens().first(where: { $0.id == area.displayID }) else { return nil }
        let (dx, dy) = (screen.frame.minX - area.screenFrame.minX, screen.frame.minY - area.screenFrame.minY)
        return (area.rect.offsetBy(dx: dx, dy: dy), area.displayID, screen.frame)
    }

    func screensChanged() {
        guard !panels.isEmpty, let moved = rearranged(area) else { return }
        area = moved
        if !dims.isEmpty { dim(around: area) }
        if controls != nil { placeControls() }
    }

    private func placeControls() {
        guard let controls else { return }
        let all = screens(), own = all.first { $0.id == area.displayID }
        controls.place(ControlsPlacement.frame(size: controls.size, area: area.rect, screen: own?.visibleFrame ?? area.screenFrame,
                                               others: all.filter { $0.id != area.displayID }.map(\.visibleFrame), gap: ChromeDrawing.capturePanelGap))
    }
}
