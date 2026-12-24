import CoreGraphics
import Foundation

/// Scrolls the area for the user, a step at a time: the next one goes out
/// when the stitcher has said what came of the last. Steps come on top of
/// what the user scrolls.
@MainActor
final class AutoScroller {
    enum State: CaseIterable {
        case off, scrolling
        /// It waits: whatever is under the pointer would be scrolled.
        case pointerOutside
        /// Nothing moves any more.
        case ended
    }

    /// Where the steps go, as it is before each of them.
    struct Place {
        /// In points.
        var area: CGRect
        /// Whether the pointer is over it, with nothing of ours between.
        var isUnderPointer: Bool
        /// The way the capture grows, once that is known.
        var axis: Axis?
    }

    private(set) var state = State.off { didSet { if state != oldValue { onState?(state) } } }
    var onState: ((State) -> Void)?

    /// Between the first picture and the first step.
    private static let pause: TimeInterval = 0.3
    /// Between two looks at whether it is time for a step.
    private static let tick: TimeInterval = 0.02
    private static let betweenSteps: TimeInterval = 0.06
    /// The screen sends no picture when nothing changes: that nothing came of
    /// a step shows only after this long.
    private static let silence: TimeInterval = 0.35
    /// In points. A step is a quarter of the area, but no longer, so that the
    /// next picture has most of the last one in it.
    private static let longestStep = 120, shortestStep = 16
    /// After a loss the step is short until so many went well.
    private static let goodSteps = 8
    /// So many steps in a row that moved nothing are the end, when they took
    /// this long: a page may be loading more.
    private static let stepsAtTheEnd = 3, secondsAtTheEnd: TimeInterval = 1

    /// What came of the last step.
    private enum Answer {
        case moved, still
        /// The picture could not be placed.
        case strayed
    }

    private let scrolls: ScrollSending
    private let place: () -> Place
    private let now: () -> TimeInterval
    private let later: Later.Runner
    /// Tells what waits for this run from what waited for an earlier one.
    private var id = 0
    private var run = Run()

    /// What it knows since the start.
    private struct Run {
        var axis = Axis.vertical
        /// nil until something came.
        var answer: Answer? = .moved
        var steppedAt = -TimeInterval.infinity
        /// Steps in a row that moved nothing, and when the first one was.
        var stills = 0, stillSince: TimeInterval = 0
        /// Whether anything was added to the capture, ever and since it last
        /// turned round.
        var hasGrown = false, hasGrownSinceTurning = false
        /// How often the step was halved, and how many went well since.
        var halvings = 0, good = 0
        /// While it goes back to the last picture that was placed: how far.
        var wentBack: Int?
    }

    init(_ scrolls: ScrollSending, place: @escaping () -> Place, now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
         later: @escaping Later.Runner = Later.onMain) {
        (self.scrolls, self.place, self.now, self.later) = (scrolls, place, now, later)
    }

    var isGoingOn: Bool { state == .scrolling || state == .pointerOutside }

    /// The first step waits for the first picture: what scrolls away before
    /// that would not be in the capture.
    func start() {
        id += 1
        run = Run()
        state = place().isUnderPointer ? .scrolling : .pointerOutside
    }

    func stop() { end(as: .off) }

    /// What came of a picture.
    func pushed(_ push: Push) {
        guard isGoingOn else { return }
        switch push {
        case .full: stop()
        case .appended:
            (run.hasGrown, run.hasGrownSinceTurning) = (true, true)
            run.answer = .moved
        case .first: lookAgain(after: Self.pause)
        case .revisited: run.answer = .moved
        case .noMotion:
            // On the way back it is the place that was looked for.
            if run.wentBack != nil { run.answer = .moved } else if run.answer != .moved { run.answer = .still }
        case .lost, .ambiguous: run.answer = .strayed
        }
    }

    private func end(as state: State) {
        id += 1
        self.state = state
    }

    private func lookAgain(after delay: TimeInterval) {
        later(delay) { [weak self, id] in
            MainActor.assumeIsolated { if let self, id == self.id { self.look() } }
        }
    }

    private func look() {
        lookAgain(after: Self.tick)
        let place = place()
        guard place.isUnderPointer else { return wait() }
        state = .scrolling
        let waited = now() - run.steppedAt
        guard waited >= Self.betweenSteps, let answer = run.answer ?? (waited >= Self.silence ? silent : nil) else { return }
        // Whatever else is known, the capture grows along its own.
        if let axis = place.axis { run.axis = axis }
        if goesOn(after: answer, in: place) { step(in: place) }
    }

    /// Nothing changed: where the picture was not placed it is not now either.
    private var silent: Answer { run.wentBack == nil ? .still : .strayed }

    /// What was not answered yet never will be.
    private func wait() {
        state = .pointerOutside
        if run.answer == nil || run.answer == .still { run.answer = run.wentBack == nil ? .moved : .strayed }
    }

    private func goesOn(after answer: Answer, in place: Place) -> Bool {
        switch answer {
        case .moved:
            if run.wentBack == nil { run.good += 1 }
            if run.good == Self.goodSteps { (run.halvings, run.good) = (max(run.halvings - 1, 0), 0) }
            (run.stills, run.wentBack) = (0, nil)
            return true
        case .still: return goesOnStill(in: place)
        case .strayed: return goesBack(in: place)
        }
    }

    private func goesOnStill(in place: Place) -> Bool {
        if run.stills == 0 { run.stillSince = run.steppedAt }
        run.stills += 1
        guard run.stills >= Self.stepsAtTheEnd, now() - run.stillSince >= Self.secondsAtTheEnd else { return true }
        // What never moved may be something that only scrolls sideways.
        guard !run.hasGrown, place.axis == nil, run.axis == .vertical else {
            end(as: .ended)
            return false
        }
        run.axis = .horizontal
        run.stills = 0
        return true
    }

    /// Back in shorter steps to the last picture that was placed. When it is
    /// not where it was, or the shortest steps get no further, it is the
    /// user's turn.
    private func goesBack(in place: Place) -> Bool {
        run.stills = 0
        if let wentBack = run.wentBack {
            guard CGFloat(wentBack) < length(of: place) else {
                stop()
                return false
            }
            return true
        }
        let tooLong = stepLength(in: place)
        run.halvings += 1
        if stepLength(in: place) == tooLong {
            run.halvings -= 1
            guard run.hasGrownSinceTurning else {
                stop()
                return false
            }
        }
        (run.wentBack, run.good, run.hasGrownSinceTurning) = (0, 0, false)
        return true
    }

    private func step(in place: Place) {
        let length = stepLength(in: place)
        (run.steppedAt, run.answer) = (now(), nil)
        if let wentBack = run.wentBack { run.wentBack = wentBack + length }
        scrolls.scroll(by: run.wentBack == nil ? length : -length, along: run.axis)
    }

    /// Of the area, along the way it goes.
    private func length(of place: Place) -> CGFloat { run.axis == .vertical ? place.area.height : place.area.width }

    private func stepLength(in place: Place) -> Int {
        let usual = min(Self.longestStep, max(Int(length(of: place) / 4), 1))
        return max(usual >> run.halvings, min(usual, Self.shortestStep))
    }
}
