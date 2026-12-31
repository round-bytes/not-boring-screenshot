import AppKit
import UniformTypeIdentifiers

/// Uploads captures and says how each upload goes, through `setStatus`, for
/// the card that shows it: from the destination's readiness, through the
/// progress, to the link on the clipboard or a short message of our own.
///
/// One upload per capture at a time; it counts, and shows as `.uploading`,
/// from the press until it ends or is cancelled. A cancel is immediate for the
/// person: the capture is idle at once, and whatever the cancelled call returns
/// later is ignored. Every upload ends in `.done`, `.failed` or (cancelled)
/// `.idle`, never staying in `.uploading`.
///
/// The main thread never waits here: readiness, the core and any copy of the
/// file are awaited off it, and the core is never called on it.
@MainActor
final class UploadCoordinator {
    static let notReadyMessage = String(localized: .uploadNotReady)
    static let noConnectionMessage = String(localized: .uploadNoConnection)
    static let driveFullMessage = String(localized: .uploadDriveFull)
    static let failedMessage = String(localized: .uploadFailed)
    static let reconnectMessage = String(localized: .uploadReconnect(service: DriveService.name))

    private let destination: UploadDestination
    private let settings: AppSettings
    private let pasteboard: NSPasteboard
    private let setStatus: (CardStatus, UUID) -> Void
    private let showCloudSettings: () -> Void
    /// Names a file the way Save would.
    private let actions: CaptureActions
    /// Where a converted copy is made.
    private let store: CaptureStore
    private let isBeingMade: (UUID) -> Bool
    /// Told when a link is on the clipboard while its file is still being sent.
    var onEarlyLink: (() -> Void)?

    /// One upload of one capture, told apart from a later one of the same
    /// capture by its number.
    private final class Run {
        let number: Int
        var task: Task<Void, Never>?
        /// Made off the main thread once the destination is ready.
        var token: CancelToken?
        /// The largest share reported so far.
        var fraction = 0.0
        /// The link put on the clipboard before the file was sent.
        var earlyLink: String?

        init(number: Int) { self.number = number }
    }

    /// The uploads under way, by capture.
    private var running: [UUID: Run] = [:]
    /// Every upload's task until it has returned, cancelled ones included.
    private var tasks: [Int: Task<Void, Never>] = [:]
    private var lastNumber = 0

    /// `actions` names an unsaved capture's file
    /// (the app's own, so a name given to a capture is used); a converted copy
    /// is made under `store`; `isBeingMade` says whether a capture's GIF is
    /// still being made. Nothing is asked of a destination until someone
    /// uploads.
    init(destination: UploadDestination, settings: AppSettings, pasteboard: NSPasteboard = .general,
         setStatus: @escaping (CardStatus, UUID) -> Void, showCloudSettings: @escaping () -> Void,
         actions: CaptureActions, store: CaptureStore, isBeingMade: @escaping (UUID) -> Bool = { _ in false }) {
        self.destination = destination
        self.settings = settings
        self.pasteboard = pasteboard
        self.setStatus = setStatus
        self.showCloudSettings = showCloudSettings
        self.actions = actions
        self.store = store
        self.isBeingMade = isBeingMade
    }

    /// Starts uploading `capture`, which shows as uploading at once, while the
    /// destination is asked whether it is ready. Does nothing while it is
    /// uploading already, or while its GIF is being made.
    func upload(_ capture: Capture) {
        let id = capture.id
        guard running[id] == nil, !isBeingMade(id) else { return }
        lastNumber += 1
        let run = Run(number: lastNumber)
        running[id] = run
        setStatus(.uploading(0), id)
        let destination = destination
        let makePublic = settings.sharePublicly, folder = settings.driveFolder
        let number = run.number
        let task = Task { [weak self] in
            await self?.perform(run, of: capture, to: destination, folder: folder, makePublic: makePublic)
            self?.tasks[number] = nil
        }
        run.task = task
        tasks[number] = task
    }

    /// Stops the capture's upload: idle at once, and free to be uploaded again.
    func cancel(id: UUID) {
        guard let run = running.removeValue(forKey: id) else { return }
        // Cancelling the task raises the token from another thread; so does
        // this, for a call that does not watch its task.
        run.task?.cancel()
        if let token = run.token { DispatchQueue.global(qos: .userInitiated).async { token.cancel() } }
        takeBackLink(of: run)
        setStatus(.idle, id)
    }

    func isUploading(_ id: UUID) -> Bool { running[id] != nil }

    /// How many captures are uploading now.
    var uploadCount: Int { running.count }

    /// Whether any capture is uploading now.
    var isUploadingAny: Bool { !running.isEmpty }

    /// Stops every upload, as `cancel(id:)` stops one.
    func cancelAll() {
        for id in Array(running.keys) { cancel(id: id) }
    }

    /// Returns once every upload started so far has returned, those that were
    /// cancelled included. For tests, which wait on it.
    func settled() async {
        while let task = tasks.values.first {
            await task.value
        }
    }

    // MARK: One upload

    private func isCurrent(_ run: Run, _ id: UUID) -> Bool { running[id] === run }

    private func perform(_ run: Run, of capture: Capture, to destination: UploadDestination, folder: String, makePublic: Bool) async {
        let id = capture.id
        let ready = await destination.isReady()
        guard isCurrent(run, id) else { return }
        guard ready else { return fail(id, Self.notReadyMessage, opensSettings: true) }

        let token = await Self.makeToken()
        guard isCurrent(run, id) else { return }
        run.token = token

        let prepared: PreparedFile
        do {
            prepared = try await prepare(capture)
        } catch {
            guard isCurrent(run, id) else { return }
            return fail(id, Self.failedMessage)
        }
        // Not before the destination's call has returned, however it ends:
        // the core reads the file until it sees the token.
        defer { prepared.removeCopy() }
        guard isCurrent(run, id) else { return }

        let number = run.number
        let progress: @Sendable (Double) -> Void = { [weak self] fraction in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.progressed(fraction, id: id, number: number) } }
        }
        var file = prepared.file
        file.folder = folder
        if settings.copyLinkWhenUploadStarts {
            file.onLink = { [weak self] link in
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.linkKnown(link, id: id, number: number) } }
            }
        }
        do {
            let uploaded = try await destination.upload(file, makePublic: makePublic, progress: progress, cancel: token)
            guard isCurrent(run, id) else { return }
            running[id] = nil
            // Something else may have been copied since the link was.
            if run.earlyLink != uploaded.link { copy(uploaded.link) }
            settings.recentUploads = RecentUpload(name: file.name, link: uploaded.link).added(to: settings.recentUploads)
            setStatus(.done(link: uploaded.link, isPublic: uploaded.isPublic), id)
        } catch {
            guard isCurrent(run, id) else { return }
            let failure = Self.failure(for: error)
            takeBackLink(of: run)
            fail(id, failure.message, opensSettings: failure.opensSettings)
        }
    }

    private func copy(_ link: String) {
        pasteboard.clearContents()
        pasteboard.setString(link, forType: .string)
    }

    private func linkKnown(_ link: String, id: UUID, number: Int) {
        guard let run = running[id], run.number == number, run.earlyLink == nil else { return }
        run.earlyLink = link
        copy(link)
        onEarlyLink?()
    }

    /// A link that will never open anything does not stay on the clipboard.
    private func takeBackLink(of run: Run) {
        guard let link = run.earlyLink, pasteboard.string(forType: .string) == link else { return }
        pasteboard.clearContents()
    }

    private func fail(_ id: UUID, _ message: String, opensSettings: Bool = false) {
        running[id] = nil
        setStatus(.failed(message), id)
        if opensSettings { showCloudSettings() }
    }

    /// A share that arrives after its upload ended, or that is no larger than
    /// the last one, is dropped.
    private func progressed(_ fraction: Double, id: UUID, number: Int) {
        guard let run = running[id], run.number == number else { return }
        let fraction = min(max(fraction, 0), 1)
        guard fraction > run.fraction else { return }
        run.fraction = fraction
        setStatus(.uploading(fraction), id)
    }

    /// What the person is told, by the kind of error only: never anything an
    /// error carries. Every case is listed, so a new one has to be decided.
    static func failure(for error: Error) -> (message: String, opensSettings: Bool) {
        guard let error = error as? CloudError else { return (failedMessage, false) }
        switch error {
        // A wrong client ID or secret is mended where a reconnect is.
        case .ReconnectRequired, .ClientRejected: return (reconnectMessage, true)
        // Signed out meanwhile, or stopped by the core when nobody cancelled.
        case .NotConnected, .NotConfigured, .Cancelled: return (notReadyMessage, true)
        case .Network: return (noConnectionMessage, false)
        case .QuotaExceeded: return (driveFullMessage, false)
        case .TimedOut, .StateMismatch, .AccessDenied, .Server, .Io, .Store: return (failedMessage, false)
        }
    }

    /// The core's token, made off the main thread.
    private nonisolated static func makeToken() async -> CancelToken {
        CancelToken()
    }

    // MARK: The file

    private struct PreparedFile {
        let file: UploadFile
        /// Made for this upload alone, in a folder of its own.
        let copy: URL?

        func removeCopy() {
            if let copy { try? FileManager.default.removeItem(at: copy.deletingLastPathComponent()) }
        }
    }

    /// The saved file under its own name, when it is still there. Otherwise
    /// the file Save would write, under the name Save would give it: the
    /// session file itself when it is already in that format (a recording, a
    /// PNG), else a copy in the export format, made for this upload.
    private func prepare(_ capture: Capture) async throws -> PreparedFile {
        let file = try await prepareOriginal(capture)
        guard settings.uploadQuality == .optimized, capture.media == .image else { return file }
        return await optimized(file, scale: capture.scale) ?? file
    }

    /// The same picture as a smaller WebP; nil when that would not be smaller,
    /// or cannot be made (a very long picture).
    private func optimized(_ original: PreparedFile, scale: CGFloat) async -> PreparedFile? {
        let source = original.file.url, url = store.uploadCopyURL(fileExtension: ExportFormat.webp.fileExtension)
        guard await Self.writeOptimized(source, scale: scale, to: url) else { return nil }
        original.removeCopy()
        let name = (original.file.name as NSString).deletingPathExtension + "." + ExportFormat.webp.fileExtension
        return PreparedFile(file: Self.file(url, named: name), copy: url)
    }

    private nonisolated static func writeOptimized(_ source: URL, scale: CGFloat, to destination: URL) async -> Bool {
        guard let size = (try? source.resourceValues(forKeys: [.fileSizeKey]))?.fileSize,
              let data = try? ExportFormat.encodeFile(at: source, scale: scale, as: .webp, quality: UploadQuality.optimizedQuality),
              data.count < size else { return false }
        do {
            try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: destination, options: .withoutOverwriting)
            return true
        } catch {
            return false
        }
    }

    private func prepareOriginal(_ capture: Capture) async throws -> PreparedFile {
        if let saved = capture.savedURL, FileManager.default.fileExists(atPath: saved.path) {
            return PreparedFile(file: Self.file(saved, named: saved.lastPathComponent), copy: nil)
        }
        let name = actions.exportName(for: capture)
        guard let format = actions.exportFormat(for: capture), ExportFormat(fileExtension: capture.fileURL.pathExtension) != format else {
            return PreparedFile(file: Self.file(capture.fileURL, named: name), copy: nil)
        }
        let url = store.uploadCopyURL(fileExtension: format.fileExtension)
        let copy = PreparedFile(file: Self.file(url, named: name), copy: url)
        do {
            try await Self.export(capture.fileURL, scale: capture.scale, as: format, to: url)
        } catch {
            copy.removeCopy()
            throw error
        }
        return copy
    }

    private nonisolated static func export(_ source: URL, scale: CGFloat, as format: ExportFormat, to destination: URL) async throws {
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try ExportFormat.export(source, scale: scale, as: format, to: destination)
    }

    private static func file(_ url: URL, named name: String) -> UploadFile {
        UploadFile(url: url, name: name, mimeType: mimeType(for: name))
    }

    /// From the name's extension; `application/octet-stream` when unknown.
    static func mimeType(for name: String) -> String {
        UTType(filenameExtension: (name as NSString).pathExtension)?.preferredMIMEType ?? "application/octet-stream"
    }
}
