import AppKit

/// Where the camera's picture goes in the recorded area.
enum CameraPlacement {
    /// At the bottom right; smaller than `size` in an area that does not
    /// hold it.
    static func start(_ size: CameraSize, shape: CameraShape = .circle, in area: CGRect) -> CGRect {
        let room = min(area.width, area.height), wanted = ChromeDrawing.inPictureInset
        let inset = room > 4 * wanted ? wanted : 0
        let wide = shape.size(height: 900).width / 900
        let height = min(size.side, area.height - 2 * inset, (area.width - 2 * inset) / wide).rounded(.down)
        let box = shape.size(height: height)
        return CGRect(x: area.maxX - inset - box.width, y: area.minY + inset, width: box.width, height: box.height)
    }

    /// `frame`, moved as little as it takes to be inside `area`.
    static func inside(_ frame: CGRect, _ area: CGRect) -> CGRect {
        CGRect(origin: CGPoint(x: min(max(frame.minX, area.minX), area.maxX - frame.width),
                               y: min(max(frame.minY, area.minY), area.maxY - frame.height)), size: frame.size)
    }
}

/// The camera in the recorded area: a picture of the chosen shape that can be
/// dragged about in it, or all of it.
@MainActor
final class CameraBubblePanel: CapturePanel, MadeForRecordings {
    private(set) var isFullscreen = false
    private var area: CGRect
    /// Where the small picture is, or will be again.
    private var small: CGRect
    private let shape: CameraShape
    private let view: CameraView

    var cornerRadius: CGFloat { view.layer?.cornerRadius ?? 0 }

    /// `picture` is a layer that shows what the camera sees.
    init(picture: CALayer, size: CameraSize, shape: CameraShape = .circle, area: CGRect) {
        self.area = area
        self.shape = shape
        small = CameraPlacement.start(size, shape: shape, in: area)
        view = CameraView(picture: picture)
        view.frame.size = small.size
        super.init(content: view, glass: false)
        // Under the rings and the keys, also when a click brings it forward.
        level = NSWindow.Level(rawValue: Self.recordingLevel.rawValue - 1)
        view.onDrag = { [weak self] in self?.drag(to: $0) }
        arrange()
    }

    /// Its lower left corner to `origin`, or as near as the area allows.
    func drag(to origin: CGPoint) {
        guard !isFullscreen else { return }
        small = CameraPlacement.inside(CGRect(origin: origin, size: small.size), area)
        arrange()
    }

    /// Over all of what is recorded, and back.
    func toggleFullscreen() {
        isFullscreen.toggle()
        arrange()
    }

    /// What is being recorded moved: the picture stays where it was in it.
    func move(to area: CGRect) {
        small = CameraPlacement.inside(small.offsetBy(dx: area.minX - self.area.minX, dy: area.minY - self.area.minY), area)
        self.area = area
        arrange()
    }

    private func arrange() {
        place(isFullscreen ? area : small)
        view.layer?.cornerRadius = isFullscreen ? 0 : shape.cornerRadius(of: small.size)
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
        setAccessibilityLabel(String(localized: .permissionCamera))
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
