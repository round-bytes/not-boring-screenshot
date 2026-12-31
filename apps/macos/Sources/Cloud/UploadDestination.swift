import Foundation

/// A file on disk to upload, with the name and type it gets there.
struct UploadFile {
    let url: URL
    let name: String
    let mimeType: String
    /// The Google Drive folder it goes into.
    var folder = DriveFolder.usual
    /// Asks for the link before the file is sent; called at most once, on a
    /// background thread. The link opens nothing until the upload is over.
    var onLink: (@Sendable (String) -> Void)?
}

/// Where an uploaded file can be found.
struct UploadedFile: Equatable {
    let link: String
    let isPublic: Bool
}

protocol UploadDestination: AnyObject {
    /// Set up and connected; false too when the Keychain cannot be read.
    /// Never waits on the caller's thread.
    func isReady() async -> Bool
    /// Uploads `file`, calling `progress` with the share sent so far (0...1)
    /// on a background thread as it arrives. Throws a `CloudError`; raising
    /// `cancel`, or cancelling the task, ends it with `CloudError.Cancelled`.
    func upload(_ file: UploadFile, makePublic: Bool, progress: @escaping @Sendable (Double) -> Void,
                cancel: CancelToken) async throws -> UploadedFile
}

/// Turns the core's byte counts into the share of the file sent, and hands on
/// a link that is known early.
final class UploadFraction: UploadProgress {
    private let report: @Sendable (Double) -> Void
    private let link: (@Sendable (String) -> Void)?

    init(_ report: @escaping @Sendable (Double) -> Void, link: (@Sendable (String) -> Void)? = nil) {
        self.report = report
        self.link = link
    }

    func wantsLink() -> Bool { link != nil }

    func onLink(link: String) { self.link?(link) }

    func onProgress(sent: UInt64, total: UInt64) {
        // An empty file is sent once it is reported at all.
        report(total == 0 ? 1 : min(1, Double(sent) / Double(total)))
    }
}

extension UploadRequest {
    init(_ file: UploadFile, makePublic: Bool) {
        self.init(path: file.url.path, name: file.name, mimeType: file.mimeType, makePublic: makePublic, folder: file.folder)
    }
}

extension UploadedFile {
    init(_ result: UploadResult) {
        self.init(link: result.link, isPublic: result.isPublic)
    }
}
