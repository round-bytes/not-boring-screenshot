import CoreMedia
import CoreVideo
import ScreenCaptureKit

/// Takes the screen's frames to the stitcher, one at a time on a queue of its
/// own. While one is being placed only the newest of the others is kept: what
/// lies between two frames that overlap is not needed.
final class FramePump: @unchecked Sendable {
    /// What a capture comes to.
    enum Outcome {
        case picture(CGImage)
        /// The stitcher broke, and only the first frame is left.
        case firstFrame(CGImage)
        case nothing
    }

    /// What came of a frame, and how long the capture is now.
    var onPush: ((Push, Int) -> Void)?
    var onPreview: ((ScrollingPreview) -> Void)?
    /// The stitcher broke. Nothing more is taken.
    var onFailure: ((Error) -> Void)?

    private static let previewSide: UInt32 = 640
    private static let betweenPreviews = 0.1

    private let stitcher: StitcherHandleProtocol
    private let width: Int, height: Int
    private let colorSpace: CGColorSpace
    private let now: () -> TimeInterval
    private let queue = DispatchQueue(label: "com.roundbytes.notboringscreenshot.stitch", qos: .userInitiated)

    private let lock = NSLock()
    /// Under the lock.
    private var waiting: CVPixelBuffer?, isBusy = false, isClosed = false, hasTaken = false

    /// On the queue.
    private var first: Data?
    private var lastPreview = -Double.infinity, isPreviewDue = false

    init(_ stitcher: StitcherHandleProtocol, width: Int, height: Int, colorSpace: CGColorSpace, now: @escaping () -> TimeInterval) {
        self.stitcher = stitcher
        (self.width, self.height, self.colorSpace, self.now) = (width, height, colorSpace, now)
    }

    /// Whether any frame has come.
    var hasFrame: Bool { lock.withLock { hasTaken } }

    /// From any thread; returns at once.
    func take(_ sample: CMSampleBuffer) {
        guard sample.isWholeFrame, let picture = CMSampleBufferGetImageBuffer(sample),
              CVPixelBufferGetWidth(picture) == width, CVPixelBufferGetHeight(picture) == height else { return }
        let isIdle = lock.withLock {
            guard !isClosed else { return false }
            waiting = picture
            hasTaken = true
            defer { isBusy = true }
            return !isBusy
        }
        if isIdle { queue.async { self.work() } }
    }

    /// Takes no more frames, places the one that is waiting and returns what
    /// there is.
    func finish() async -> Outcome {
        close(keepingWaiting: true)
        return await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: self.outcome()) }
        }
    }

    /// Takes no more frames.
    func close(keepingWaiting: Bool = false) {
        lock.withLock {
            isClosed = true
            if !keepingWaiting { waiting = nil }
        }
    }

    // MARK: On the queue

    private func work() {
        while let frame = next() { autoreleasepool { push(frame) } }
    }

    /// The stream has few buffers to draw in and gets this one back before
    /// the frame is placed.
    private func next() -> Data? {
        while let picture = newest() {
            if let frame = Self.packed(picture) { return frame }
        }
        return nil
    }

    private func newest() -> CVPixelBuffer? {
        lock.withLock {
            defer { waiting = nil }
            isBusy = waiting != nil
            return waiting
        }
    }

    private func push(_ frame: Data) {
        if first == nil { first = frame }
        do {
            let outcome = try stitcher.push(bgra: frame)
            if outcome == .full { close() }
            onPush?(outcome, Int(stitcher.length()))
            switch outcome {
            case .appended, .full: showPreview()
            case .first, .noMotion, .revisited, .ambiguous, .lost: break
            }
        } catch {
            close()
            onFailure?(error)
        }
    }

    /// Now, or as soon as the last one is old enough.
    private func showPreview() {
        guard !isPreviewDue else { return }
        let wait = lastPreview + Self.betweenPreviews - now()
        guard wait > 0 else { return makePreview() }
        isPreviewDue = true
        queue.asyncAfter(deadline: .now() + wait) { [weak self] in
            self?.isPreviewDue = false
            self?.makePreview()
        }
    }

    private func makePreview() {
        lastPreview = now()
        // nil once the capture is finished.
        guard let axis = stitcher.axis(), let image = stitcher.preview(maxSide: Self.previewSide)?.image(in: colorSpace) else { return }
        onPreview?(ScrollingPreview(image: image, axis: axis))
    }

    private func outcome() -> Outcome {
        if let whole = stitcher.finish()?.image(in: colorSpace) { return .picture(whole) }
        return first.flatMap(image(ofFrame:)).map(Outcome.firstFrame) ?? .nothing
    }

    private func image(ofFrame bgra: Data) -> CGImage? {
        guard let provider = CGDataProvider(data: bgra as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: colorSpace,
                       bitmapInfo: [.byteOrder32Little, CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue)],
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    /// The buffer's pixels without what pads its rows.
    static func packed(_ picture: CVPixelBuffer) -> Data? {
        guard CVPixelBufferLockBaseAddress(picture, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(picture, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(picture) else { return nil }
        let row = CVPixelBufferGetWidth(picture) * 4, height = CVPixelBufferGetHeight(picture), stride = CVPixelBufferGetBytesPerRow(picture)
        guard stride > row else { return Data(bytes: base, count: row * height) }
        var data = Data(capacity: row * height)
        for y in 0..<height { data.append(base.advanced(by: y * stride).assumingMemoryBound(to: UInt8.self), count: row) }
        return data
    }
}

extension CMSampleBuffer {
    /// Whether the sample carries a picture: the stream also sends samples
    /// that only say that nothing changed.
    var isWholeFrame: Bool {
        guard CMSampleBufferIsValid(self) else { return false }
        let info = (CMSampleBufferGetSampleAttachmentsArray(self, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]])?.first
        guard let status = info?[.status] as? Int else { return true }
        return status == SCFrameStatus.complete.rawValue
    }
}

private extension Stitched {
    func image(in colorSpace: CGColorSpace) -> CGImage? {
        ImageCodec.makeImage(rgba: rgba, width: Int(width), height: Int(height), colorSpace: colorSpace)
    }
}
