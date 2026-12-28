import CoreGraphics

/// Where the pointer was at any moment, evened out over a while.
struct PointerPath {
    let samples: [ClickTrack.Click]

    /// The average over `window` seconds round `time`; nil without samples.
    func position(at time: Double, window: Double = 0) -> CGPoint? {
        guard !samples.isEmpty else { return nil }
        guard window > 0 else { return exact(at: time) }
        let steps = 8
        var sum = CGPoint.zero
        for step in 0...steps {
            let point = exact(at: time + window * (Double(step) / Double(steps) - 0.5))
            sum.x += point.x
            sum.y += point.y
        }
        return CGPoint(x: sum.x / CGFloat(steps + 1), y: sum.y / CGFloat(steps + 1))
    }

    /// Between the two samples round `time`; the first or last beyond them.
    private func exact(at time: Double) -> CGPoint {
        var low = 0, high = samples.count
        while low < high {
            let middle = (low + high) / 2
            if samples[middle].time < time { low = middle + 1 } else { high = middle }
        }
        if low == 0 { return CGPoint(x: samples[0].x, y: samples[0].y) }
        if low == samples.count { return CGPoint(x: samples[low - 1].x, y: samples[low - 1].y) }
        let before = samples[low - 1], after = samples[low]
        let way = (time - before.time) / max(after.time - before.time, 1e-6)
        return CGPoint(x: before.x + (after.x - before.x) * way, y: before.y + (after.y - before.y) * way)
    }
}
