import CoreGraphics
import Foundation

/// A part of the recording that is shown larger.
struct ZoomPart: Equatable, Identifiable {
    let id: Int
    var start: TimeInterval
    var end: TimeInterval
    /// How much larger; nil for as much as the style says.
    var scale: Double?
    /// The point of the picture (0 to 1 from its lower left corner) in the
    /// middle; nil for where the pointer goes.
    var spot: CGPoint?
    /// Made from clicks, and not changed by hand since.
    var isFromClicks = false

    var length: TimeInterval { end - start }

    /// Time enough to go in and out.
    static let shortest: TimeInterval = 1
    /// Of one that is added.
    static let usual: TimeInterval = 3
}

/// The parts of a recording, in order and clear of each other.
extension [ZoomPart] {
    /// In before a click, out after the last one of a stretch; clicks closer
    /// than `ZoomPlan.join` share one. `duration` nil is one without an end.
    static func fromClicks(_ clicks: [ClickTrack.Click], duration: TimeInterval? = nil) -> [ZoomPart] {
        var parts: [ZoomPart] = []
        for click in clicks.sorted(by: { $0.time < $1.time }) {
            let start = click.time - ZoomPlan.lead, end = click.time + ZoomPlan.hold
            if let last = parts.indices.last, start <= parts[last].end + ZoomPlan.join {
                parts[last].end = Swift.max(parts[last].end, end)
            } else {
                parts.append(ZoomPart(id: parts.count, start: start, end: end, isFromClicks: true))
            }
        }
        guard let duration else { return parts }
        return parts.compactMap { part in
            var part = part
            (part.start, part.end) = (Swift.max(part.start, 0), Swift.min(part.end, duration))
            return part.length > 0 ? part : nil
        }
    }

    private var nextID: Int { (map(\.id).max() ?? -1) + 1 }

    /// With a part added where `time` is, as long as there is room for;
    /// nil on another part, or where there is too little room.
    func adding(at time: TimeInterval, spot: CGPoint? = nil, duration: TimeInterval) -> (parts: [ZoomPart], id: Int)? {
        guard !contains(where: { $0.start <= time && time < $0.end }) else { return nil }
        let from = filter { $0.end <= time }.map(\.end).max() ?? 0, to = filter { $0.start > time }.map(\.start).min() ?? duration
        guard to - from >= ZoomPart.shortest else { return nil }
        let length = Swift.min(ZoomPart.usual, to - from), start = Swift.min(Swift.max(time, from), to - length), id = nextID
        let part = ZoomPart(id: id, start: start, end: start + length, spot: spot)
        return ((self + [part]).sorted { $0.start < $1.start }, id)
    }

    /// The part changed by hand: it stays when those from clicks go.
    func changing(_ id: Int, _ change: (inout ZoomPart) -> Void) -> [ZoomPart] {
        map { part in
            guard part.id == id else { return part }
            var part = part
            change(&part)
            part.isFromClicks = false
            return part
        }
    }

    /// Moved to begin at `start`, as far as its neighbours let it.
    func moving(_ id: Int, to start: TimeInterval, duration: TimeInterval) -> [ZoomPart] {
        guard let part = first(where: { $0.id == id }) else { return self }
        let room = room(round: part, duration: duration)
        let start = Swift.min(Swift.max(start, room.lowerBound), Swift.max(room.upperBound - part.length, room.lowerBound))
        return changing(id) { $0.start = start; $0.end = start + part.length }
    }

    /// One end moved to `time`, as far as its neighbour and its other end
    /// let it.
    func moving(_ edge: TrimRange.Edge, of id: Int, to time: TimeInterval, duration: TimeInterval) -> [ZoomPart] {
        guard let part = first(where: { $0.id == id }) else { return self }
        let room = room(round: part, duration: duration), shortest = Swift.min(ZoomPart.shortest, part.length)
        return changing(id) {
            switch edge {
            case .start: $0.start = Swift.max(Swift.min(time, part.end - shortest), room.lowerBound)
            case .end: $0.end = Swift.min(Swift.max(time, part.start + shortest), room.upperBound)
            }
        }
    }

    private func room(round part: ZoomPart, duration: TimeInterval) -> ClosedRange<TimeInterval> {
        let from = filter { $0.id != part.id && $0.end <= part.start }.map(\.end).max() ?? 0
        let to = filter { $0.id != part.id && $0.start >= part.end }.map(\.start).min() ?? duration
        return from...Swift.max(to, from)
    }

    /// With those from clicks, or without: the ones placed by hand stay, and
    /// come first where both are.
    func fromClicks(_ isOn: Bool, _ clicks: [ClickTrack.Click], duration: TimeInterval) -> [ZoomPart] {
        var parts = filter { !$0.isFromClicks }
        guard isOn else { return parts }
        for part in Self.fromClicks(clicks, duration: duration) where !parts.contains(where: { $0.start < part.end && part.start < $0.end }) {
            parts.append(ZoomPart(id: parts.nextID, start: part.start, end: part.end, isFromClicks: true))
        }
        return parts.sorted { $0.start < $1.start }
    }
}
