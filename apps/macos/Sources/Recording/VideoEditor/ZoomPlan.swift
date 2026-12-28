import CoreGraphics

/// When to zoom in and on what, from where the clicks were.
struct ZoomPlan {
    /// In before a click, out after the last one of a stretch; clicks closer
    /// than `join` share one.
    static let lead = 0.5, hold = 1.8, ease = 0.6, join = 1.0

    private struct Stretch {
        var start: Double, end: Double
        var clicks: [ClickTrack.Click]
    }

    private var stretches: [Stretch] = []
    private let path: PointerPath
    /// How long the view's way is evened out over, to follow without jerking.
    private static let follow = 0.8

    /// With `pointer`, the view follows it while zoomed; without, it goes from
    /// click to click.
    init(clicks: [ClickTrack.Click], pointer: [ClickTrack.Click] = []) {
        path = PointerPath(samples: pointer)
        for click in clicks.sorted(by: { $0.time < $1.time }) {
            let start = click.time - Self.lead, end = click.time + Self.hold
            if let last = stretches.indices.last, start <= stretches[last].end + Self.join {
                stretches[last].end = max(stretches[last].end, end)
                stretches[last].clicks.append(click)
            } else {
                stretches.append(Stretch(start: start, end: end, clicks: [click]))
            }
        }
    }

    /// How far in, from 0 to 1, and round which point of the picture (0 to 1).
    func state(at time: Double) -> (amount: Double, focus: CGPoint) {
        let middle = CGPoint(x: 0.5, y: 0.5)
        guard let stretch = stretches.first(where: { time >= $0.start && time <= $0.end }), let first = stretch.clicks.first else {
            return (0, middle)
        }
        let amount = Self.smooth((time - stretch.start) / Self.ease) * Self.smooth((stretch.end - time) / Self.ease)
        if let followed = path.position(at: time, window: Self.follow) { return (amount, followed) }
        var focus = CGPoint(x: first.x, y: first.y)
        // Across to each later click, arriving as it happens.
        for click in stretch.clicks.dropFirst() {
            let way = Self.smooth((time - (click.time - Self.ease)) / Self.ease)
            focus.x += (click.x - focus.x) * way
            focus.y += (click.y - focus.y) * way
        }
        return (amount, focus)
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
