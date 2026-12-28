import Foundation

/// One editor session per capture id. Sessions outlive the editor window so
/// reopening a capture restores its annotations; each keeps the original
/// decoded base in memory, because the file on disk is overwritten with the
/// flattened result.
final class EditorRegistry {
    struct Entry {
        let editor: Editor
        let decoded: ImageCodec.Decoded
    }

    private var entries: [UUID: Entry] = [:]

    /// The session for `capture`, created from its file the first time.
    func session(for capture: Capture) throws -> (editor: Editor, decoded: ImageCodec.Decoded) {
        if let entry = entries[capture.id] {
            return (entry.editor, entry.decoded)
        }
        let decoded = try ImageCodec.decode(url: capture.fileURL)
        let editor = try Editor(baseRgba: decoded.rgba, width: UInt32(decoded.width), height: UInt32(decoded.height),
                                scale: Float(decoded.scale))
        entries[capture.id] = Entry(editor: editor, decoded: decoded)
        return (editor, decoded)
    }

    /// Gives `id` a session made elsewhere: an opened project's.
    func adopt(_ editor: Editor, decoded: ImageCodec.Decoded, for id: UUID) {
        entries[id] = Entry(editor: editor, decoded: decoded)
    }

    /// The session `id` already has; never makes one.
    func existing(id: UUID) -> Entry? {
        entries[id]
    }

    func contains(id: UUID) -> Bool {
        entries[id] != nil
    }

    func discard(id: UUID) {
        entries[id] = nil
    }
}
