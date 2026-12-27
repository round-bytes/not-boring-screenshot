import Foundation

/// The places a capture can be uploaded to.
enum UploadDestinationKind: String, CaseIterable {
    case googleDrive, notBoringCloud

    var title: String {
        switch self {
        case .googleDrive: "Google Drive"
        case .notBoringCloud: "Not Boring Cloud"
        }
    }
}

/// A file on disk to upload, with the name and type it gets there.
struct UploadFile {
    let url: URL
    let name: String
    let mimeType: String
}

/// Where an uploaded file can be found.
struct UploadedFile: Equatable {
    let link: String
    let isPublic: Bool
}

protocol UploadDestination: AnyObject {
    var kind: UploadDestinationKind { get }
    /// Set up and connected; false too when the Keychain cannot be read.
    /// Never waits on the caller's thread.
    func isReady() async -> Bool
    /// Uploads `file`, calling `progress` with the share sent so far (0...1)
    /// on a background thread as it arrives. Throws a `CloudError`; raising
    /// `cancel`, or cancelling the task, ends it with `CloudError.Cancelled`.
    func upload(_ file: UploadFile, makePublic: Bool, progress: @escaping @Sendable (Double) -> Void,
                cancel: CancelToken) async throws -> UploadedFile
}

/// Turns the core's byte counts into the share of the file sent.
final class UploadFraction: UploadProgress {
    private let report: @Sendable (Double) -> Void

    init(_ report: @escaping @Sendable (Double) -> Void) {
        self.report = report
    }

    func onProgress(sent: UInt64, total: UInt64) {
        // An empty file is sent once it is reported at all.
        report(total == 0 ? 1 : min(1, Double(sent) / Double(total)))
    }
}

extension UploadRequest {
    init(_ file: UploadFile, makePublic: Bool) {
        self.init(path: file.url.path, name: file.name, mimeType: file.mimeType, makePublic: makePublic)
    }
}

extension UploadedFile {
    init(_ result: UploadResult) {
        self.init(link: result.link, isPublic: result.isPublic)
    }
}
