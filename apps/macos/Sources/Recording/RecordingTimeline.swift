import CoreMedia

/// Where a moment of the clock lies in the movie: the time since the first
/// picture, less the pauses. Pictures and sound both go through it, so they
/// stay together however often the recording is paused.
struct RecordingTimeline {
    private struct Pause {
        let from: CMTime
        /// nil while it lasts.
        var to: CMTime?

        func contains(_ moment: CMTime) -> Bool { moment >= from && to.map { moment < $0 } ?? true }
    }

    private(set) var start: CMTime?
    private var pauses: [Pause] = []

    var isPaused: Bool { pauses.last.map { $0.to == nil } ?? false }

    /// The first picture. Later calls change nothing.
    mutating func begin(at time: CMTime) {
        if start == nil { start = time }
    }

    mutating func pause(at time: CMTime) {
        if !isPaused { pauses.append(Pause(from: time)) }
    }

    mutating func resume(at time: CMTime) {
        guard isPaused, let last = pauses.popLast() else { return }
        pauses.append(Pause(from: last.from, to: CMTimeMaximum(time, last.from)))
    }

    /// nil when that moment is not in the movie.
    func time(of moment: CMTime) -> CMTime? {
        guard let start, moment >= start, !pauses.contains(where: { $0.contains(moment) }) else { return nil }
        return recorded(at: moment)
    }

    /// How much of the movie there is at `now`.
    func recorded(at now: CMTime) -> CMTime {
        guard let start, now > start else { return .zero }
        return pauses.reduce(now - start) { total, pause in
            let from = CMTimeMaximum(pause.from, start), to = CMTimeMinimum(pause.to ?? now, now)
            return to > from ? total - (to - from) : total
        }
    }

    /// The parts of a stretch of time that are in the movie.
    func pieces(from: CMTime, to: CMTime) -> [(from: CMTime, to: CMTime)] {
        guard let start else { return [] }
        var next = CMTimeMaximum(from, start), found: [(from: CMTime, to: CMTime)] = []
        for pause in pauses where next < to && pause.from < to {
            let end = pause.to ?? to
            guard end > next else { continue }
            if pause.from > next { found.append((next, pause.from)) }
            next = end
        }
        if next < to { found.append((next, to)) }
        return found
    }
}
