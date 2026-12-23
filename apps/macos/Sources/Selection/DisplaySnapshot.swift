import AppKit

/// Takes a picture of a whole display, for Freeze screen and the magnifier.
protocol DisplaySnapshotting {
    func snapshot(_ display: CGDirectDisplayID) async throws -> CGImage
}

/// The capturer's own display capture, so a snapshot leaves out exactly what
/// a capture leaves out. The pointer is never in it.
struct CapturerSnapshots: DisplaySnapshotting {
    let capturer: ScreenCapturer

    func snapshot(_ display: CGDirectDisplayID) async throws -> CGImage {
        try await capturer.captureDisplay(display, showsCursor: false).image
    }
}

/// Cutting captures out of a display's snapshot.
enum DisplaySnapshot {
    /// Asks for every display's snapshot at once and returns those that came
    /// before `limit` was over. One that never comes holds nothing up.
    @MainActor
    static func take(_ displays: [CGDirectDisplayID], from source: DisplaySnapshotting,
                     limit: @escaping @MainActor () async -> Void) async -> [CGDirectDisplayID: CGImage] {
        guard !displays.isEmpty else { return [:] }
        var images: [CGDirectDisplayID: CGImage] = [:]
        var answered = 0
        var tasks: [Task<Void, Never>] = []
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            var waiting: CheckedContinuation<Void, Never>? = continuation
            func finish() {
                waiting?.resume()
                waiting = nil
            }
            for display in displays {
                tasks.append(Task { @MainActor in
                    let image = try? await source.snapshot(display)
                    guard waiting != nil else { return }         // too late: this display stays live
                    images[display] = image
                    answered += 1
                    if answered == displays.count { finish() }
                })
            }
            tasks.append(Task { @MainActor in
                await limit()
                finish()
            })
        }
        tasks.forEach { $0.cancel() }
        return images
    }

    /// The part of `image`, a picture of the display at `screenFrame`, that
    /// `rect` (global points) covers; nil when it is not wholly on it.
    static func crop(_ image: CGImage, to rect: CGRect, screenFrame: CGRect) -> CapturedImage? {
        guard screenFrame.width > 0, screenFrame.insetBy(dx: -0.5, dy: -0.5).contains(rect) else { return nil }
        let scale = CGFloat(image.width) / screenFrame.width
        let local = Geometry.displayLocalRect(fromGlobal: rect, screenFrame: screenFrame)
        let size = Geometry.pixelSize(points: rect.size, scale: scale)
        // The size a live capture of the same rectangle has, kept inside.
        let x = min(max(Int((local.minX * scale).rounded()), 0), max(image.width - size.width, 0))
        let y = min(max(Int((local.minY * scale).rounded()), 0), max(image.height - size.height, 0))
        return image.cropping(to: CGRect(x: x, y: y, width: size.width, height: size.height))
            .map { CapturedImage(image: $0, scale: scale) }
    }
}

/// A display's frozen picture, under the selection overlay's dimming.
@MainActor
final class FrozenView: NSView {
    private let picture = CALayer()

    var image: CGImage? {
        didSet {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            picture.contents = image
            CATransaction.commit()
        }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        picture.contentsGravity = .resize
        picture.frame = bounds
        layer?.addSublayer(picture)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        picture.frame = bounds
        CATransaction.commit()
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
