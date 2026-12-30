import CoreGraphics

/// How far in the view is at any moment, and on what.
struct ZoomPlan {
    /// In before a click, out after the last one of a stretch; clicks closer
    /// than `join` share one.
    static let lead = 0.5, hold = 1.8, ease = 0.6, join = 1.0

    private let parts: [ZoomPart]
    private let clicks: [ClickTrack.Click]
    private let path: PointerPath
    /// Whether parts made from clicks follow the pointer too, and do not go
    /// from click to click.
    private let follows: Bool
    /// How long the view's way is evened out over, to follow without jerking.
    private static let follow = 0.8

    init(parts: [ZoomPart], track: ClickTrack, follows: Bool = true) {
        self.parts = parts
        clicks = track.clicks.sorted { $0.time < $1.time }
        path = PointerPath(samples: track.pointer)
        self.follows = follows
    }

    /// How far in, from 0 to 1, round which point of the picture (0 to 1),
    /// and how much larger that is when the part has a scale of its own.
    func state(at time: Double) -> (amount: Double, focus: CGPoint, scale: Double?) {
        guard let part = parts.first(where: { time >= $0.start && time <= $0.end }) else { return (0, CGPoint(x: 0.5, y: 0.5), nil) }
        let amount = Self.smooth((time - part.start) / Self.ease) * Self.smooth((part.end - time) / Self.ease)
        return (amount, focus(of: part, at: time), part.scale)
    }

    private func focus(of part: ZoomPart, at time: Double) -> CGPoint {
        if let spot = part.spot { return spot }
        if follows || !part.isFromClicks, let followed = path.position(at: time, window: Self.follow) { return followed }
        let clicks = clicks.filter { $0.time >= part.start && $0.time <= part.end }
        guard let first = clicks.first else { return CGPoint(x: 0.5, y: 0.5) }
        var focus = CGPoint(x: first.x, y: first.y)
        // Across to each later click, arriving as it happens.
        for click in clicks.dropFirst() {
            let way = Self.smooth((time - (click.time - Self.ease)) / Self.ease)
            focus.x += (click.x - focus.x) * way
            focus.y += (click.y - focus.y) * way
        }
        return focus
    }

    static func smooth(_ value: Double) -> Double {
        let t = min(max(value, 0), 1)
        return t * t * (3 - 2 * t)
    }

    /// The piece of the picture, in 0 to 1, that fills it at `scale` round
    /// `focus`, never reaching past an edge.
    static func crop(scale: Double, focus: CGPoint) -> CGRect {
        let side = 1 / max(scale, 1)
        return CGRect(x: min(max(focus.x - side / 2, 0), 1 - side), y: min(max(focus.y - side / 2, 0), 1 - side), width: side, height: side)
    }
}
