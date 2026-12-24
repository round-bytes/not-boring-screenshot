import CoreMedia

/// The part of a recording that is kept.
struct TrimRange: Equatable {
    enum Edge: CaseIterable { case start, end }

    /// The least that can be kept, in seconds.
    static let shortest: TimeInterval = 0.1

    let duration: TimeInterval
    private(set) var start: TimeInterval = 0
    private(set) var end: TimeInterval

    init(duration: TimeInterval) {
        self.duration = duration
        end = duration
    }

    var length: TimeInterval { end - start }
    var isWhole: Bool { start == 0 && end == duration }
    var timeRange: CMTimeRange {
        CMTimeRange(start: CMTime(seconds: start, preferredTimescale: MovieWriter.timescale), end: CMTime(seconds: end, preferredTimescale: MovieWriter.timescale))
    }

    subscript(edge: Edge) -> TimeInterval { edge == .start ? start : end }

    /// As far as the recording and the other end let it.
    mutating func move(_ edge: Edge, to time: TimeInterval) {
        switch edge {
        case .start: start = max(min(time, end - Self.shortest), 0)
        case .end: end = min(max(time, start + Self.shortest), duration)
        }
    }

    func clamp(_ time: TimeInterval) -> TimeInterval { min(max(time, start), end) }
}

/// Where the times of a recording are on the strip. The handles stand
/// outside what is kept, so the first and the last picture show whole.
struct TrimStripLayout {
    let bounds: CGRect
    let duration: TimeInterval

    /// How far beside a handle a press still takes it.
    private static let reach: CGFloat = 6
    /// The narrowest picture, of a very tall recording.
    private static let narrowest: CGFloat = 24

    /// What the pictures fill.
    var track: CGRect { bounds.insetBy(dx: ChromeDrawing.trimHandleWidth, dy: 0) }

    func x(of time: TimeInterval) -> CGFloat { duration > 0 ? track.minX + track.width * time / duration : track.minX }

    func time(at x: CGFloat) -> TimeInterval { track.width > 0 ? min(max((x - track.minX) / track.width, 0), 1) * duration : 0 }

    func handle(_ edge: TrimRange.Edge, of range: TrimRange) -> CGRect {
        let x = x(of: range[edge]), width = ChromeDrawing.trimHandleWidth
        return CGRect(x: edge == .start ? x - width : x, y: bounds.minY, width: width, height: bounds.height)
    }

    /// The end that a press at `x` takes, if any.
    func edge(at x: CGFloat, of range: TrimRange) -> TrimRange.Edge? {
        func distance(_ edge: TrimRange.Edge) -> CGFloat { abs(handle(edge, of: range).midX - x) }
        let near = TrimRange.Edge.allCases.min { distance($0) < distance($1) }
        return near.flatMap { distance($0) <= ChromeDrawing.trimHandleWidth / 2 + Self.reach ? $0 : nil }
    }

    func pictureWidth(aspect: CGFloat) -> CGFloat { max(track.height * aspect, Self.narrowest) }

    /// The time in the middle of what shows of each picture; the last one may
    /// be cut off.
    func pictureTimes(aspect: CGFloat) -> [TimeInterval] {
        let width = pictureWidth(aspect: aspect)
        return (0..<max(Int((track.width / width).rounded(.up)), 1)).map {
            let left = CGFloat($0) * width
            return time(at: track.minX + (left + min(left + width, track.width)) / 2)
        }
    }
}
