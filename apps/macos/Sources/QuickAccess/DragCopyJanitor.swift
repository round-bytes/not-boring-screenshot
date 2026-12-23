import Foundation

/// Owns the temporary, readably named copies made when a thumbnail is dragged
/// into another app. Captures can hold sensitive content, so a copy never
/// outlives its use:
/// - a drag that ends without a drop removes the copy at once;
/// - a drop removes it after `delay`, long enough for the receiving app to
///   read the file;
/// - closing a thumbnail removes it unless such a delayed removal is pending;
/// - deleting a capture removes it at once.
/// Anything left behind (the app quit within the delay) is caught by the
/// 24-hour launch purge, because the copies live under the `CaptureStore` root.
@MainActor
final class DragCopyJanitor {
    typealias Scheduler = (TimeInterval, @escaping @MainActor @Sendable () -> Void) -> Void

    private let store: CaptureStore
    private let delay: TimeInterval
    private let schedule: Scheduler
    /// Bumped on every copy, so a delayed removal from an older drag does not
    /// delete a newer copy.
    private var generations: [UUID: Int] = [:]
    private var pendingRemoval: Set<UUID> = []

    init(store: CaptureStore, delay: TimeInterval = 60, schedule: @escaping Scheduler = { delay, work in
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { MainActor.assumeIsolated { work() } }
    }) {
        self.store = store
        self.delay = delay
        self.schedule = schedule
    }

    /// The capture whose converted file is on the clipboard, if any.
    private var clipboardOwner: UUID?

    /// A copy for dragging, in `format` (PNG is a byte copy of the session
    /// file, and so is no format; the others are re-encoded from it).
    func copy(_ capture: Capture, name: String, format: ExportFormat? = .png) -> URL? {
        generations[capture.id, default: 0] += 1
        pendingRemoval.remove(capture.id)
        return try? store.dragCopy(of: capture.fileURL, id: capture.id, name: name, format: format, scale: capture.scale)
    }

    /// The file Copy puts on the clipboard for a recording, and when the
    /// export format is not PNG. It stays while it may still be pasted: until the next such copy
    /// replaces it, the capture is deleted, or the launch purge.
    func clipboardCopy(_ capture: Capture, name: String, format: ExportFormat?) -> URL? {
        clipboardOwner = capture.id
        return try? store.clipboardCopy(of: capture.fileURL, name: name, format: format, scale: capture.scale)
    }

    func dragEnded(_ id: UUID, succeeded: Bool) {
        guard succeeded else {
            remove(id)
            return
        }
        pendingRemoval.insert(id)
        let generation = generations[id, default: 0]
        schedule(delay) { [weak self] in
            guard let self, self.generations[id, default: 0] == generation, self.pendingRemoval.contains(id) else { return }
            self.remove(id)
        }
    }

    func captureClosed(_ id: UUID) {
        guard !pendingRemoval.contains(id) else { return }
        remove(id)
    }

    func captureDeleted(_ id: UUID) {
        remove(id)
        if clipboardOwner == id {
            clipboardOwner = nil
            store.removeClipboardCopy()
        }
    }

    private func remove(_ id: UUID) {
        pendingRemoval.remove(id)
        store.removeDragCopies(id: id)
    }
}
