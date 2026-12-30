import Foundation

/// Where the pointer was and when it clicked during a recording, kept in a
/// file beside its movie. It never leaves the session folder.
struct ClickTrack: Codable, Equatable {
    struct Click: Codable, Equatable {
        /// Seconds into the movie.
        var time: Double
        /// 0 to 1 across the picture, from its lower left corner.
        var x: Double, y: Double
    }

    var clicks: [Click] = []
    /// Where the pointer was, many times a second; outside 0 to 1 when it had
    /// left the picture.
    var pointer: [Click] = []
    /// Each look the pointer had, and when it took which; none when nobody
    /// knew.
    var shapes: [PointerShape] = []
    var looks: [PointerShape.Change] = []
    /// How many points wide the recorded part of the screen was; 0 if unknown.
    var pointsWide = 0.0

    static func url(beside movie: URL) -> URL { movie.deletingPathExtension().appendingPathExtension("clicks.json") }

    /// Empty when the movie has no track.
    static func read(beside movie: URL) -> ClickTrack {
        (try? Data(contentsOf: url(beside: movie))).flatMap { try? JSONDecoder().decode(ClickTrack.self, from: $0) } ?? ClickTrack()
    }

    /// With nothing in it there is no file.
    func write(beside movie: URL) {
        let url = Self.url(beside: movie)
        guard !clicks.isEmpty || !pointer.isEmpty, let data = try? JSONEncoder().encode(self) else {
            try? FileManager.default.removeItem(at: url)
            return
        }
        try? data.write(to: url)
    }

    /// The pointer looks like `shape` from `time` on.
    mutating func note(_ shape: PointerShape, at time: Double) {
        let index = shapes.firstIndex(of: shape) ?? shapes.count
        guard looks.last?.index != index else { return }
        if index == shapes.count { shapes.append(shape) }
        looks.append(PointerShape.Change(time: time, index: index))
    }

    /// The track of the part of the movie from `start` to `end`.
    func cut(from start: Double, to end: Double) -> ClickTrack {
        func part(_ all: [Click]) -> [Click] {
            all.filter { $0.time >= start && $0.time <= end }.map { Click(time: $0.time - start, x: $0.x, y: $0.y) }
        }
        // The look it had at the start goes on from there.
        let before = looks.last { $0.time <= start }.map { [PointerShape.Change(time: 0, index: $0.index)] } ?? []
        let after = looks.filter { $0.time > start && $0.time <= end }.map { PointerShape.Change(time: $0.time - start, index: $0.index) }
        return ClickTrack(clicks: part(clicks), pointer: part(pointer), shapes: shapes, looks: before + after, pointsWide: pointsWide)
    }
}

extension ClickTrack {
    /// A track written before the pointer was followed has clicks only.
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        clicks = try values.decodeIfPresent([Click].self, forKey: .clicks) ?? []
        pointer = try values.decodeIfPresent([Click].self, forKey: .pointer) ?? []
        shapes = try values.decodeIfPresent([PointerShape].self, forKey: .shapes) ?? []
        looks = try values.decodeIfPresent([PointerShape.Change].self, forKey: .looks) ?? []
        pointsWide = try values.decodeIfPresent(Double.self, forKey: .pointsWide) ?? 0
    }
}
