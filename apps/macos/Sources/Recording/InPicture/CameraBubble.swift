import AppKit

/// Where the camera's picture goes in the recorded area.
enum CameraPlacement {
    /// Round, at the bottom right; smaller than `size` in an area that does
    /// not hold it.
    static func start(_ size: CameraSize, in area: CGRect) -> CGRect {
        let room = min(area.width, area.height), wanted = ChromeDrawing.inPictureInset
        let inset = room > 4 * wanted ? wanted : 0
        let side = min(size.side, room - 2 * inset)
        return CGRect(x: area.maxX - inset - side, y: area.minY + inset, width: side, height: side)
    }

    /// `frame`, moved as little as it takes to be inside `area`.
    static func inside(_ frame: CGRect, _ area: CGRect) -> CGRect {
        CGRect(origin: CGPoint(x: min(max(frame.minX, area.minX), area.maxX - frame.width),
                               y: min(max(frame.minY, area.minY), area.maxY - frame.height)), size: frame.size)
    }
}

/// The camera in the recorded area: a round picture that can be dragged about
/// in it, or all of it.
@MainActor
final class CameraBubblePanel: CapturePanel, MadeForRecordings {
    private(set) var isFullscreen = false
    private var area: CGRect
    /// Where the round picture is, or will be again.
    private var round: CGRect
    private let view: CameraView

    var cornerRadius: CGFloat { view.layer?.cornerRadius ?? 0 }

    /// `picture` is a layer that shows what the camera sees.
    init(picture: CALayer, size: CameraSize, area: CGRect) {
        self.area = area
        round = CameraPlacement.start(size, in: area)
        view = CameraView(picture: picture)
        view.frame.size = round.size
        super.init(content: view, glass: false)
        // Under the rings and the keys, also when a click brings it forward.
        level = NSWindow.Level(rawValue: Self.recordingLevel.rawValue - 1)
        view.onDrag = { [weak self] in self?.drag(to: $0) }
        arrange()
    }

    /// Its lower left corner to `origin`, or as near as the area allows.
    func drag(to origin: CGPoint) {
        guard !isFullscreen else { return }
        round = CameraPlacement.inside(CGRect(origin: origin, size: round.size), area)
        arrange()
    }

    /// Over all of what is recorded, and back.
    func toggleFullscreen() {
        isFullscreen.toggle()
        arrange()
    }

    /// What is being recorded moved: the picture stays where it was in it.
    func move(to area: CGRect) {
        round = CameraPlacement.inside(round.offsetBy(dx: area.minX - self.area.minX, dy: area.minY - self.area.minY), area)
        self.area = area
        arrange()
    }

    private func arrange() {
        place(isFullscreen ? area : round)
        view.layer?.cornerRadius = isFullscreen ? 0 : round.width / 2
        hasShadow = !isFullscreen
        invalidateShadow()
    }
}

@MainActor
private final class CameraView: NSView {
    /// The window's lower left corner is to go here.
    var onDrag: ((CGPoint) -> Void)?
    private let picture: CALayer
    /// From the window's corner to the pointer.
    private var grip: CGPoint?

    init(picture: CALayer) {
        self.picture = picture
        super.init(frame: .zero)
        wantsLayer = true
        // Until the camera's first picture.
        layer?.backgroundColor = .black
        layer?.masksToBounds = true
        layer?.addSublayer(picture)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("Camera")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layout() {
        super.layout()
        fit()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        fit()
    }

    /// At once: a layer would glide there.
    private func fit() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        picture.frame = bounds
        CATransaction.commit()
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        let pointer = NSEvent.mouseLocation
        grip = CGPoint(x: pointer.x - window.frame.minX, y: pointer.y - window.frame.minY)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let grip else { return }
        let pointer = NSEvent.mouseLocation
        onDrag?(CGPoint(x: pointer.x - grip.x, y: pointer.y - grip.y))
    }

    override func mouseUp(with event: NSEvent) { grip = nil }
}
