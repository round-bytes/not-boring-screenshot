import AppKit

/// What is on the screen round a recording in progress: the dimming and the
/// controls.
@MainActor
final class RecordingStage: AreaStage {
    private(set) var controls: RecordingControlsPanel?
    var onControl: ((RecordingControl) -> Void)?
    /// Where the controls were dragged to; nil while they follow the area.
    private var moved: CGPoint?

    override var panelGap: CGFloat { ChromeDrawing.recordingControlsGap }
    override var mayStandBeside: Bool { true }

    func showControls(beside area: ChosenArea) {
        guard controls == nil else { return move(to: area) }
        let panel = RecordingControlsPanel()
        panel.onControl = { [weak self] in self?.onControl?($0) }
        panel.onMove = { [weak self] in
            self?.moved = $0
            self?.placePanels()
        }
        controls = panel
        show(panel, beside: area)
    }

    func show(_ state: RecordingState, elapsed: TimeInterval) {
        guard let controls else { return }
        controls.show(state, elapsed: elapsed)
        // The time got a digit longer, or the meter appeared.
        if controls.size != controls.frame.size { placePanels() }
    }

    /// Where they were dragged to, whole on the display they are most on;
    /// back beside the area when that place is on no display any more.
    override func placePanels() {
        guard let controls, let moved else { return super.placePanels() }
        let frame = CGRect(origin: moved, size: controls.size)
        func shared(_ screen: CGRect) -> CGFloat {
            let part = screen.intersection(frame)
            return part.isNull ? 0 : part.width * part.height
        }
        guard let screen = visibleFrames.max(by: { shared($0) < shared($1) }), shared(screen) > 0 else {
            self.moved = nil
            return super.placePanels()
        }
        controls.place(CGRect(x: min(max(frame.minX, screen.minX), screen.maxX - frame.width),
                              y: min(max(frame.minY, screen.minY), screen.maxY - frame.height), width: frame.width, height: frame.height))
    }

    override func clear() {
        super.clear()
        (controls, moved) = (nil, nil)
    }
}
