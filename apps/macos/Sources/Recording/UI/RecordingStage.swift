import AppKit

/// What is on the screen round a recording in progress: the dimming and the
/// controls.
@MainActor
final class RecordingStage: AreaStage {
    private(set) var controls: RecordingControlsPanel?
    var onControl: ((RecordingControl) -> Void)?

    func showControls(beside area: ChosenArea) {
        guard controls == nil else { return move(to: area) }
        let panel = RecordingControlsPanel()
        panel.onControl = { [weak self] in self?.onControl?($0) }
        controls = panel
        show(panel, beside: area)
    }

    func show(_ state: RecordingState, elapsed: TimeInterval) {
        guard let controls else { return }
        controls.show(state, elapsed: elapsed)
        // The time got a digit longer, or the meter appeared.
        if controls.size != controls.frame.size { placePanels() }
    }

    override func clear() {
        super.clear()
        controls = nil
    }
}
