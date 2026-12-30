import AppKit

/// Moves a window along a pace's curve, frame by frame. The system's own
/// window animation stops where a curve first reaches its end, so it cannot
/// go a little past a place and come back.
@MainActor
final class WindowSlide: NSObject {
    private static var underWay: [ObjectIdentifier: WindowSlide] = [:]

    private weak var window: NSWindow?
    private let from: CGPoint, to: CGPoint
    private let pace: Motion.Pace
    private let completion: () -> Void
    private var link: CADisplayLink?
    private var start: CFTimeInterval?

    /// Slides `window` from where it is to `origin`, in place of any slide of
    /// it under way. At once when it is not on screen or motion is reduced.
    /// `completion` runs on arrival, not when another slide or `stop` ends it.
    static func move(_ window: NSWindow, to origin: CGPoint, at pace: Motion.Pace, completion: @escaping () -> Void = {}) {
        stop(window)
        guard window.isVisible, pace.currentDuration > 0, let screen = window.screen ?? NSScreen.main else {
            window.setFrameOrigin(origin)
            return completion()
        }
        let slide = WindowSlide(window, to: origin, at: pace, completion: completion)
        underWay[ObjectIdentifier(window)] = slide
        slide.link = screen.displayLink(target: slide, selector: #selector(step(_:)))
        slide.link?.add(to: .main, forMode: .common)
    }

    /// Where a slide under way takes the window.
    static func target(of window: NSWindow) -> CGPoint? { underWay[ObjectIdentifier(window)]?.to }

    /// Leaves the window where it is.
    static func stop(_ window: NSWindow) {
        underWay.removeValue(forKey: ObjectIdentifier(window))?.link?.invalidate()
    }

    private init(_ window: NSWindow, to: CGPoint, at pace: Motion.Pace, completion: @escaping () -> Void) {
        self.window = window
        from = window.frame.origin
        self.to = to
        self.pace = pace
        self.completion = completion
    }

    @objc private func step(_ link: CADisplayLink) {
        guard let window else {
            // It went away: nothing is left to move.
            link.invalidate()
            Self.underWay = Self.underWay.filter { $0.value !== self }
            return
        }
        // The first frame already shows it on its way.
        let begin = start ?? link.timestamp
        start = begin
        let time = (link.targetTimestamp - begin) / pace.duration
        let progress = pace.progress(at: time)
        window.setFrameOrigin(CGPoint(x: from.x + (to.x - from.x) * progress, y: from.y + (to.y - from.y) * progress))
        guard time >= 1 else { return }
        Self.stop(window)
        completion()
    }
}

extension Motion.Pace {
    /// How far along a change is, 0 to 1 and past it where the curve goes
    /// there, when `time` (0 to 1) of it has gone.
    func progress(at time: Double) -> Double {
        guard time > 0 else { return 0 }
        guard time < 1 else { return 1 }
        func bezier(_ t: Double, _ first: Float, _ second: Float) -> Double {
            3 * (1 - t) * (1 - t) * t * Double(first) + 3 * (1 - t) * t * t * Double(second) + t * t * t
        }
        // The curve's x only grows, so halving finds the point over `time`.
        var low = 0.0, high = 1.0
        for _ in 0..<24 {
            let middle = (low + high) / 2
            if bezier(middle, curve[0], curve[2]) < time { low = middle } else { high = middle }
        }
        return bezier((low + high) / 2, curve[1], curve[3])
    }
}
