import CoreGraphics
import Foundation

/// The session folder that holds capture files until the user saves them.
struct CaptureStore {
    let root: URL

    /// Production: Caches/com.roundbytes.notboringscreenshot/Captures.
    init(root: URL) {
        self.root = root
    }

    static var defaultRoot: URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return caches
            .appendingPathComponent("com.roundbytes.notboringscreenshot", isDirectory: true)
            .appendingPathComponent("Captures", isDirectory: true)
    }

    /// `root/<uuid>.<extension>`. Creates `root` if needed.
    func newFileURL(id: UUID, media: MediaType = .image) -> URL {
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root.appendingPathComponent("\(id.uuidString).\(media.fileExtension)", isDirectory: false)
    }

    /// Removes capture files and drag copies last modified more than `age`
    /// seconds before `now`. Returns how many files were removed.
    @discardableResult
    func purge(olderThan age: TimeInterval, now: Date) throws -> Int {
        let fm = FileManager.default
        guard fm.fileExists(atPath: root.path) else { return 0 }
        let cutoff = now.addingTimeInterval(-age)
        var removed = try purgeFiles(in: root, before: cutoff)
        if fm.fileExists(atPath: dragRoot.path) {
            for folder in try fm.contentsOfDirectory(at: dragRoot, includingPropertiesForKeys: [.isDirectoryKey]) {
                guard (try? folder.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { continue }
                removed += try purgeFiles(in: folder, before: cutoff)
                if (try? fm.contentsOfDirectory(atPath: folder.path).isEmpty) == true {
                    try? fm.removeItem(at: folder)
                }
            }
        }
        return removed
    }

    private func purgeFiles(in folder: URL, before cutoff: Date) throws -> Int {
        let fm = FileManager.default
        let files = try fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey])
        var removed = 0
        for file in files {
            let values = try file.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey])
            guard values.isRegularFile == true, let modified = values.contentModificationDate, modified < cutoff else { continue }
            try fm.removeItem(at: file)
            removed += 1
        }
        return removed
    }

    // MARK: Drag copies

    /// Temporary copies made for dragging a capture into another app, so the
    /// receiving app sees a readable name instead of a UUID. They live under
    /// the same root, so the launch purge covers them.
    var dragRoot: URL { root.appendingPathComponent("Drag", isDirectory: true) }

    /// Copies `file` to `Drag/<id>/<name>`, replacing an earlier copy, and
    /// dates it now so the age limit counts from the drag. A format other
    /// than PNG re-encodes the pixels (`scale` sets the file's DPI); without
    /// a format the file is copied as it is.
    func dragCopy(of file: URL, id: UUID, name: String, format: ExportFormat? = .png, scale: CGFloat = 1) throws -> URL {
        try exportCopy(of: file, into: dragRoot.appendingPathComponent(id.uuidString, isDirectory: true),
                       name: name, format: format, scale: scale)
    }

    /// The file put on the clipboard when the session file will not do: a
    /// converted screenshot, or a recording under its name. There is one at a time: making a new one removes the last.
    var clipboardFolder: URL { dragRoot.appendingPathComponent("Clipboard", isDirectory: true) }

    func clipboardCopy(of file: URL, name: String, format: ExportFormat?, scale: CGFloat) throws -> URL {
        try exportCopy(of: file, into: clipboardFolder, name: name, format: format, scale: scale)
    }

    func removeClipboardCopy() {
        try? FileManager.default.removeItem(at: clipboardFolder)
    }

    private func exportCopy(of file: URL, into folder: URL, name: String, format: ExportFormat?, scale: CGFloat) throws -> URL {
        let fm = FileManager.default
        if fm.fileExists(atPath: folder.path) {
            try fm.removeItem(at: folder)
        }
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(name, isDirectory: false)
        try ExportFormat.export(file, scale: scale, as: format, to: url, fileManager: fm)
        try? fm.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
        return url
    }

    /// Where the copy an upload sends goes, when the session file will not
    /// do: a folder of its own under the drag root, so two uploads never share
    /// one and the launch purge covers a copy a quit left behind. The folder
    /// is not made here.
    func uploadCopyURL(fileExtension: String) -> URL {
        dragRoot.appendingPathComponent("Upload-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent("upload.\(fileExtension)", isDirectory: false)
    }

    /// Removes every drag copy of one capture.
    func removeDragCopies(id: UUID) {
        try? FileManager.default.removeItem(at: dragRoot.appendingPathComponent(id.uuidString, isDirectory: true))
    }
}
