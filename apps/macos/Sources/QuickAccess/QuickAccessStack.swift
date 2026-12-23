import Foundation

/// The captures shown as thumbnails, plus the recently closed ones that
/// Restore Recently Closed can bring back.
///
/// At most `maxVisible` are open. The newest is last (drawn on top); adding
/// to a full stack retires the oldest into the recently closed list.
struct QuickAccessStack {
    static let maxVisible = 5, maxRecentlyClosed = 5

    /// Oldest first (bottom of the stack); never more than `maxVisible`.
    private(set) var items: [Capture] = []
    /// Most recently closed last.
    private var recentlyClosed: [Capture] = []
    /// Retired by `add` or `restoreLast` and not yet collected by the caller.
    private var evicted: [Capture] = []
    /// Fell off the recently closed list, so can no longer come back, and
    /// not yet collected by the caller.
    private var forgotten: [Capture] = []

    /// Every open item, oldest first.
    var visible: [Capture] { items }

    /// Adds on top. Returns the item retired to make room, if any.
    @discardableResult
    mutating func add(_ c: Capture) -> Capture? {
        items.removeAll { $0.id == c.id }
        recentlyClosed.removeAll { $0.id == c.id }
        items.append(c)
        return enforceLimit()
    }

    /// The items retired since the last call, oldest first.
    mutating func drainEvicted() -> [Capture] {
        defer { evicted = [] }
        return evicted
    }

    /// Captures that can no longer be restored since the last call.
    mutating func drainForgotten() -> [Capture] {
        defer { forgotten = [] }
        return forgotten
    }

    /// True while the capture is open or can still be restored.
    func contains(id: UUID) -> Bool {
        items.contains { $0.id == id } || recentlyClosed.contains { $0.id == id }
    }

    @discardableResult
    private mutating func enforceLimit() -> Capture? {
        var last: Capture?
        while items.count > Self.maxVisible {
            let oldest = items.removeFirst()
            remember(oldest)
            evicted.append(oldest)
            last = oldest
        }
        return last
    }

    /// Closes an item; it can be restored later.
    mutating func close(id: UUID) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        remember(items.remove(at: index))
    }

    mutating func closeAll() {
        let closing = items
        items.removeAll()
        closing.forEach { remember($0) }
    }

    /// Removes an item for good (it was deleted); it cannot be restored.
    mutating func remove(id: UUID) {
        forgotten.removeAll { $0.id == id }
        items.removeAll { $0.id == id }
        recentlyClosed.removeAll { $0.id == id }
        evicted.removeAll { $0.id == id }
    }

    /// Brings back the most recently closed item, on top. A full stack
    /// retires its oldest item (see `drainEvicted`).
    mutating func restoreLast() -> Capture? {
        guard let capture = recentlyClosed.popLast() else { return nil }
        items.append(capture)
        enforceLimit()
        return capture
    }

    /// Same id, new file or savedURL. Also updates a recently closed copy.
    mutating func replace(_ c: Capture) {
        if let index = items.firstIndex(where: { $0.id == c.id }) { items[index] = c }
        if let index = recentlyClosed.firstIndex(where: { $0.id == c.id }) { recentlyClosed[index] = c }
    }

    func item(id: UUID) -> Capture? {
        items.first { $0.id == id }
    }

    func recentlyClosedItem(id: UUID) -> Capture? {
        recentlyClosed.first { $0.id == id }
    }

    private mutating func remember(_ c: Capture) {
        recentlyClosed.append(c)
        if recentlyClosed.count > Self.maxRecentlyClosed {
            let excess = recentlyClosed.count - Self.maxRecentlyClosed
            forgotten.append(contentsOf: recentlyClosed.prefix(excess))
            recentlyClosed.removeFirst(excess)
        }
    }
}
