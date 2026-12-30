import AppKit

/// A display as the panels round an area need it.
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

/// What is on the screen round the area of a capture that takes a while: the
/// dimming, and a panel beside it. None of it is in the picture.
@MainActor
class AreaStage {
    private(set) var dims: [DimPanel] = []
    /// What they are round.
    private(set) var area: ChosenArea = (.zero, 0, .zero)
    /// What can be pressed, while it is up.
    private var panel: CapturePanel?
    private let screens: @MainActor () -> [StageScreen]

    init(screens: @escaping @MainActor () -> [StageScreen] = { StageScreen.connected }) {
        self.screens = screens
    }

    /// Between the area and the panel.
    var panelGap: CGFloat { ChromeDrawing.capturePanelGap }
    /// Whether the panel may go right or left of the area.
    var mayStandBeside: Bool { false }
    /// Every display's part that windows may use.
    var visibleFrames: [CGRect] { screens().map(\.visibleFrame) }

    var panels: [CapturePanel] { dims + [panel].compactMap { $0 } }

    /// The part of the area's display that windows may use.
    var visibleFrame: CGRect { screens().first { $0.id == area.displayID }?.visibleFrame ?? area.screenFrame }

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

    func show(_ panel: CapturePanel, beside area: ChosenArea) {
        self.area = area
        self.panel = panel
        placePanels()
        ScreenPresence.orderFront(panel)
    }

    /// The area moved or changed its size.
    func move(to area: ChosenArea) {
        self.area = area
        dims.forEach { $0.hole = area.rect }
        placePanels()
    }

    func clear() {
        panels.forEach { $0.fadeOut() }
        dims = []
        panel = nil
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
        placePanels()
    }

    func placePanels() {
        guard let panel else { return }
        panel.place(ControlsPlacement.frame(size: panel.size, area: area.rect, screen: visibleFrame,
                                            others: screens().filter { $0.id != area.displayID }.map(\.visibleFrame),
                                            gap: panelGap, beside: mayStandBeside))
    }
}
