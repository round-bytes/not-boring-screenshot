import CoreMedia
import CoreVideo
import ScreenCaptureKit

/// Takes the screen's frames to the stitcher, one at a time on a queue of its
/// own. Of those that come while one is being placed the newest goes first,
/// so that the picture keeps up with the screen. Only when it cannot be placed,
/// after a fast scroll, are the ones before it needed to get there.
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
    private static let betweenPreviews = 0.05
    /// The most the waiting frames hold.
    private static let waitingBytes = 384 << 20

    private let stitcher: StitcherHandleProtocol
    private let width: Int, height: Int
    private let colorSpace: CGColorSpace
    private let now: () -> TimeInterval
    private let queue = DispatchQueue(label: "com.roundbytes.notboringscreenshot.stitch", qos: .userInitiated)

    private let lock = NSLock()
    /// Under the lock.
    private var waiting: [Data] = [], isBusy = false, isClosed = false, hasTaken = false

    /// On the queue.
    private var first: Data?
    private var hasFailed = false
    private var lastPreview = -Double.infinity, isPreviewDue = false

    init(_ stitcher: StitcherHandleProtocol, width: Int, height: Int, colorSpace: CGColorSpace, now: @escaping () -> TimeInterval) {
        self.stitcher = stitcher
        (self.width, self.height, self.colorSpace, self.now) = (width, height, colorSpace, now)
    }

    /// Whether any frame has come.
    var hasFrame: Bool { lock.withLock { hasTaken } }

    /// From any thread. The stream has few buffers to draw in and gets this
    /// one back before the frame is placed.
    func take(_ sample: CMSampleBuffer) {
        guard sample.isWholeFrame, let picture = CMSampleBufferGetImageBuffer(sample),
              CVPixelBufferGetWidth(picture) == width, CVPixelBufferGetHeight(picture) == height,
              !lock.withLock({ isClosed }), let frame = Self.packed(picture) else { return }
        let isIdle = lock.withLock {
            guard !isClosed else { return false }
            waiting = Self.thinned(waiting + [frame], limit: Self.limit(width: width, height: height))
            hasTaken = true
            defer { isBusy = true }
            return !isBusy
        }
        if isIdle { queue.async { self.work() } }
    }

    /// How many frames of this size may wait.
    static func limit(width: Int, height: Int) -> Int {
        max(2, waitingBytes / max(width * height * 4, 1))
    }

    /// `frames`, with every other one gone if there are more than `limit`; the
    /// first and the last stay.
    static func thinned<Frame>(_ frames: [Frame], limit: Int) -> [Frame] {
        guard frames.count > limit else { return frames }
        return frames.enumerated().filter { $0.offset % 2 == 0 || $0.offset == frames.count - 1 }.map(\.element)
    }

    /// Takes no more frames, places the ones that are waiting and returns
    /// what there is.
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
            if !keepingWaiting { waiting = [] }
        }
    }

    // MARK: On the queue

    private func work() {
        while true {
            let frames = lock.withLock {
                isBusy = !waiting.isEmpty
                defer { waiting = [] }
                return waiting
            }
            guard !frames.isEmpty else { return }
            autoreleasepool { place(frames[...]) }
        }
    }

    /// The last one, and if it has too little in common with what is held,
    /// first those halfway to it.
    private func place(_ frames: ArraySlice<Data>) {
        guard !hasFailed, let last = frames.last else { return }
        // The first picture is where everything starts.
        if first == nil {
            push(frames[frames.startIndex])
            return place(frames.dropFirst())
        }
        guard frames.count > 1 else {
            push(last)
            return
        }
        let middle = frames.startIndex + frames.count / 2
        switch push(last, isTry: true) {
        case .appended, .full, .first: return
        // Down and up again meanwhile: what was between may be new.
        case .noMotion, .revisited:
            push(frames[middle], isTry: true)
            return
        case .lost, .ambiguous, nil: break
        }
        place(frames[..<middle])
        place(frames[middle...])
    }

    /// What came of the frame. Nobody is told of a try that was not placed.
    @discardableResult
    private func push(_ frame: Data, isTry: Bool = false) -> Push? {
        if first == nil { first = frame }
        do {
            let outcome = try stitcher.push(bgra: frame)
            if isTry, outcome == .lost || outcome == .ambiguous { return outcome }
            if outcome == .full { close() }
            onPush?(outcome, Int(stitcher.length()))
            switch outcome {
            case .first, .appended, .full: showPreview()
            case .noMotion, .revisited, .ambiguous, .lost: break
            }
            return outcome
        } catch {
            hasFailed = true
            close()
            onFailure?(error)
            return nil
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
        guard let image = stitcher.preview(maxSide: Self.previewSide)?.image(in: colorSpace) else { return }
        onPreview?(ScrollingPreview(image: image, axis: stitcher.axis()))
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
