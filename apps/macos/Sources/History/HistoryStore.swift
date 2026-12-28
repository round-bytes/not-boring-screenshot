import CoreGraphics
import Foundation
import ImageIO
import os

/// How long captures are kept, in the order of the slider's stops.
enum HistoryRetention: String, CaseIterable {
    case never, day1, day3, week1, month1

    /// nil keeps nothing.
    var seconds: TimeInterval? {
        let day: TimeInterval = 24 * 3600
        switch self {
        case .never: return nil
        case .day1: return day
        case .day3: return 3 * day
        case .week1: return 7 * day
        case .month1: return 30 * day
        }
    }

    var title: String {
        switch self {
        case .never: return String(localized: .settingsOptionNever)
        case .day1: return String(localized: .settingsOptionOneDay)
        case .day3: return String(localized: .settingsOptionThreeDays)
        case .week1: return String(localized: .settingsOptionOneWeek)
        case .month1: return String(localized: .settingsOptionOneMonth)
        }
    }
}

extension CaptureKind: Codable {}

/// One capture in history. Its file is `<id>.png`, or a recording's
/// `<id>.mp4` or `<id>.gif`.
struct HistoryEntry: Codable, Identifiable, Equatable {
    let id: UUID
    var createdAt: Date
    var kind: CaptureKind
    var pixelSize: CGSize
    var scale: CGFloat
    /// The capture's name, without "@2x" and extension.
    var name: String?
    /// Where these exact pixels were saved.
    var savedPath: String?
    /// Where an earlier version was saved, for Save to replace.
    var staleSavedPath: String?
    var media = MediaType.image
    /// How long a recording plays.
    var duration: TimeInterval?
    /// The bundle identifier of the app that was in front when it was taken.
    var sourceApp: String?

    var pointSize: CGSize { scale > 0 ? CGSize(width: pixelSize.width / scale, height: pixelSize.height / scale) : pixelSize }

    /// The saved file, while it exists.
    var savedURL: URL? { Self.existing(savedPath) }

    static func existing(_ path: String?) -> URL? {
        guard let path, FileManager.default.fileExists(atPath: path) else { return nil }
        return URL(fileURLWithPath: path)
    }
}

extension HistoryEntry {
    /// An index written before there were recordings has no media.
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        createdAt = try values.decode(Date.self, forKey: .createdAt)
        kind = try values.decode(CaptureKind.self, forKey: .kind)
        pixelSize = try values.decode(CGSize.self, forKey: .pixelSize)
        scale = try values.decode(CGFloat.self, forKey: .scale)
        name = try values.decodeIfPresent(String.self, forKey: .name)
        savedPath = try values.decodeIfPresent(String.self, forKey: .savedPath)
        staleSavedPath = try values.decodeIfPresent(String.self, forKey: .staleSavedPath)
        media = try values.decodeIfPresent(MediaType.self, forKey: .media) ?? .image
        duration = try values.decodeIfPresent(TimeInterval.self, forKey: .duration)
        sourceApp = try values.decodeIfPresent(String.self, forKey: .sourceApp)
    }
}

/// Past captures, kept on this Mac for as long as the setting says.
///
/// The folder holds one file per capture and an index. Only the user can read
/// them, and backups leave them out. A capture has one file, replaced whole
/// when the capture is edited: what an edit removed or covered up is not
/// kept anywhere here.
@MainActor
final class HistoryStore {
    private(set) var entries: [HistoryEntry] = []            // newest first
    /// Told after every change, with the entries whose pixels are new.
    var onChange: ((Set<UUID>) -> Void)?

    private let root: URL
    private let retention: () -> HistoryRetention
    private let now: () -> Date
    private let files = FileManager.default
    private let log = Logger(subsystem: "com.roundbytes.notboringscreenshot", category: "history")
    private var index: URL { root.appendingPathComponent("index.json", isDirectory: false) }

    /// Production: Application Support/com.roundbytes.notboringscreenshot/History.
    static var defaultRoot: URL {
        (FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory)
            .appendingPathComponent("com.roundbytes.notboringscreenshot", isDirectory: true)
            .appendingPathComponent("History", isDirectory: true)
    }

    init(root: URL, retention: @escaping () -> HistoryRetention, now: @escaping () -> Date = { Date() }) {
        self.root = root
        self.retention = retention
        self.now = now
        entries = load()
    }

    func fileURL(for id: UUID) -> URL { fileURL(for: id, media: entries.first { $0.id == id }?.media ?? .image) }

    private func fileURL(for id: UUID, media: MediaType) -> URL {
        root.appendingPathComponent("\(id.uuidString).\(media.fileExtension)", isDirectory: false)
    }

    func contains(_ id: UUID) -> Bool { entries.contains { $0.id == id } }

    // MARK: Changing

    /// Adds the capture as its session file is now, or replaces its entry
    /// and pixels. When the new pixels cannot be kept the entry goes: it
    /// must not be left with older ones. Without `name` it keeps the one it has.
    /// `sourceApp` counts only the first time: an edit is made in this app.
    func record(_ capture: Capture, name: String? = nil, sourceApp: String? = nil) {
        guard retention() != .never else { return }
        do {
            try prepareFolder()
            try put(at: fileURL(for: capture.id, media: capture.media)) { temporary in
                try files.copyItem(at: capture.fileURL, to: temporary)
                // The index can be rebuilt from the file's date.
                try files.setAttributes([.modificationDate: capture.createdAt], ofItemAtPath: temporary.path)
            }
        } catch {
            log.error("a capture was not recorded: \(error.localizedDescription, privacy: .public)")
            return remove(capture.id)
        }
        let old = entries.first { $0.id == capture.id }, name = name ?? old?.name
        // A movie that became a GIF is another file.
        if let old, old.media != capture.media { try? files.removeItem(at: fileURL(for: old.id, media: old.media)) }
        entries.removeAll { $0.id == capture.id }
        entries.append(HistoryEntry(id: capture.id, createdAt: capture.createdAt, kind: capture.kind, pixelSize: capture.pixelSize,
                                    scale: capture.scale, name: name, savedPath: capture.savedURL?.path, staleSavedPath: capture.staleSavedURL?.path,
                                    media: capture.media, duration: capture.duration,
                                    sourceApp: old == nil ? sourceApp : old?.sourceApp))
        entries.sort { $0.createdAt > $1.createdAt }
        changed([capture.id])
    }

    /// The capture was saved: only where is noted, its pixels are the same.
    func noteSaved(_ capture: Capture) {
        guard let place = entries.firstIndex(where: { $0.id == capture.id }) else { return }
        entries[place].savedPath = capture.savedURL?.path
        entries[place].staleSavedPath = capture.staleSavedURL?.path
        changed()
    }

    func rename(_ id: UUID, to name: String) {
        guard let place = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[place].name = name
        changed()
    }

    func remove(_ id: UUID) {
        guard contains(id) || files.fileExists(atPath: fileURL(for: id).path) else { return }
        delete { $0.id == id }
    }

    /// Removes everything in the folder, whatever it is.
    func clear() {
        for url in contents() { try? files.removeItem(at: url) }
        entries.removeAll { !files.fileExists(atPath: fileURL(for: $0.id, media: $0.media).path) }
        entries.isEmpty ? onChange?([]) : changed()
    }

    /// Removes what is older than the setting allows; with `keeping`, than
    /// that (the setting is about to become it).
    func purge(keeping: HistoryRetention? = nil) {
        guard let age = (keeping ?? retention()).seconds else { return clear() }
        let oldest = now().addingTimeInterval(-age)
        // Files the index does not know (unreadable ones) age as well.
        let known = Set(entries.map { fileURL(for: $0.id, media: $0.media).lastPathComponent } + [index.lastPathComponent])
        for url in contents() where !known.contains(url.lastPathComponent) {
            let date = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            if date.map({ $0 < oldest }) ?? true { try? files.removeItem(at: url) }
        }
        guard entries.contains(where: { $0.createdAt < oldest }) else { return }
        delete { $0.createdAt < oldest }
    }

    /// Deletes files first. An entry whose file could not be deleted stays
    /// listed, so that nothing is kept unseen.
    private func delete(where condition: (HistoryEntry) -> Bool) {
        entries.removeAll { entry in
            guard condition(entry) else { return false }
            let url = fileURL(for: entry.id, media: entry.media)
            try? files.removeItem(at: url)
            return !files.fileExists(atPath: url.path)
        }
        changed()
    }

    // MARK: Reading

    /// The entry as a capture of this session, on a copy of its file.
    func capture(for id: UUID, into store: CaptureStore, displayID: CGDirectDisplayID = CGMainDisplayID()) throws -> Capture {
        guard let entry = entries.first(where: { $0.id == id }) else { throw CaptureError.failed(String(localized: .errorHistoryGone)) }
        let url = store.newFileURL(id: id, media: entry.media)
        if files.fileExists(atPath: url.path) { try files.removeItem(at: url) }
        try files.copyItem(at: fileURL(for: id, media: entry.media), to: url)
        // Session files are removed a day after this date.
        try files.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
        var capture = Capture(id: id, fileURL: url, pixelSize: entry.pixelSize, scale: entry.scale, kind: entry.kind, screenRect: nil,
                              displayID: displayID, createdAt: entry.createdAt, savedURL: entry.savedURL, media: entry.media, duration: entry.duration)
        capture.staleSavedURL = HistoryEntry.existing(entry.staleSavedPath)
        return capture
    }

    // MARK: Files

    private func contents() -> [URL] {
        (try? files.contentsOfDirectory(at: root, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
    }

    private func prepareFolder() throws {
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var folder = root
        try folder.setResourceValues(values)
    }

    /// Makes a file beside `url` that only this user can read, and puts it
    /// in its place in one step.
    private func put(at url: URL, make: (URL) throws -> Void) throws {
        let temporary = root.appendingPathComponent(".new-\(UUID().uuidString)", isDirectory: false)
        do {
            try make(temporary)
            try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: temporary.path)
            guard Darwin.rename(temporary.path, url.path) == 0 else { throw CocoaError(.fileWriteUnknown) }
        } catch {
            try? files.removeItem(at: temporary)
            throw error
        }
    }

    private func changed(_ rewritten: Set<UUID> = []) {
        do {
            if entries.isEmpty {
                if files.fileExists(atPath: index.path) { try files.removeItem(at: index) }
            } else {
                let data = try JSONEncoder().encode(entries)
                try put(at: index) { try data.write(to: $0) }
            }
        } catch {
            log.error("the history index was not written: \(error.localizedDescription, privacy: .public)")
        }
        onChange?(rewritten)
    }

    /// The index, checked against the folder: entries without a file are
    /// left out, and captures it does not list (it is damaged, or was not
    /// written in time) are added from what their files say.
    private func load() -> [HistoryEntry] {
        let listed = (try? Data(contentsOf: index)).flatMap { try? JSONDecoder().decode([HistoryEntry].self, from: $0) } ?? []
        var found = Dictionary(listed.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var entries: [HistoryEntry] = []
        for url in contents() {
            guard let media = MediaType(fileExtension: url.pathExtension),
                  let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent) else { continue }
            if let entry = found.removeValue(forKey: id) ?? Self.entry(id, from: url, media: media) { entries.append(entry) }
        }
        return entries.sorted { $0.createdAt > $1.createdAt }
    }

    private static func entry(_ id: UUID, from url: URL, media: MediaType) -> HistoryEntry? {
        guard !media.isRecording else { return recording(id, from: url, media: media) }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int, let height = properties[kCGImagePropertyPixelHeight] as? Int,
              let date = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate else { return nil }
        let dpi = properties[kCGImagePropertyDPIWidth] as? Double ?? 72
        return HistoryEntry(id: id, createdAt: date, kind: .area, pixelSize: CGSize(width: width, height: height), scale: ImageCodec.scale(dpi: dpi))
    }

    /// A recording's file does not say its scale; its length is left unknown.
    private static func recording(_ id: UUID, from url: URL, media: MediaType) -> HistoryEntry? {
        guard let frame = try? PosterFrame.image(for: url, media: media),
              let date = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate else { return nil }
        return HistoryEntry(id: id, createdAt: date, kind: .recording, pixelSize: CGSize(width: frame.width, height: frame.height), scale: 1, media: media)
    }
}
