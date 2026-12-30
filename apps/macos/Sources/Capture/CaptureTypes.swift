import CoreGraphics
import Foundation

enum CaptureKind: String {
    case area, window, fullscreen
    /// An image file the user opened or pinned, copied into the store.
    case imported
    /// A screen recording.
    case recording
}

/// What kind of file a capture is.
enum MediaType: String, Codable, CaseIterable {
    case image, video, gif

    /// Of the session file, and of what a recording leaves the app as.
    var fileExtension: String {
        switch self {
        case .image: return "png"
        case .video: return "mp4"
        case .gif: return "gif"
        }
    }

    init?(fileExtension: String) {
        guard let media = Self.allCases.first(where: { $0.fileExtension == fileExtension.lowercased() }) else { return nil }
        self = media
    }

    /// A movie or a GIF leaves the app as it is, whatever the format for
    /// screenshots, and can be neither annotated nor pinned.
    var isRecording: Bool { self != .image }
}

/// One capture, stored in the session folder: a PNG, or a recording's movie
/// or GIF.
struct Capture: Identifiable, Equatable {
    let id: UUID
    var fileURL: URL
    let pixelSize: CGSize
    let scale: CGFloat
    let kind: CaptureKind
    /// Global AppKit points; area captures only.
    let screenRect: CGRect?
    let displayID: CGDirectDisplayID
    let createdAt: Date
    /// Where the user saved these exact pixels. Cleared whenever the session
    /// file is rewritten, so it never points at an older version.
    var savedURL: URL?
    /// Where an earlier version was saved, before the pixels changed. Used
    /// only for its name and so that Save replaces that file; never read.
    var staleSavedURL: URL? = nil
    var media: MediaType = .image
    /// How long a recording plays.
    var duration: TimeInterval? = nil
    /// What was in front when it was taken.
    var source: CaptureSource? = nil

    /// The same capture after its session file was rewritten with new pixels
    /// (`pixelSize` may change with a crop). The saved location becomes
    /// stale.
    func rewritten(pixelSize: CGSize, scale newScale: CGFloat? = nil) -> Capture {
        var c = Capture(id: id, fileURL: fileURL, pixelSize: pixelSize, scale: newScale ?? scale, kind: kind, screenRect: screenRect,
                        displayID: displayID, createdAt: createdAt, savedURL: nil, media: media, duration: duration)
        c.staleSavedURL = savedURL ?? staleSavedURL
        c.source = source
        return c
    }

    /// The same recording after its session file was cut to `duration`.
    func trimmed(to duration: TimeInterval) -> Capture {
        var c = rewritten(pixelSize: pixelSize)
        c.duration = duration
        return c
    }

    /// The same capture, now saved at `url`.
    func saved(at url: URL) -> Capture {
        var c = self
        c.savedURL = url
        c.staleSavedURL = nil
        return c
    }

    /// This capture with `other`'s saved location: how a copy held by one
    /// window learns that another window saved the same capture. Only the
    /// location changes; the pixels a copy describes are its own.
    func withSavedLocation(of other: Capture) -> Capture {
        guard other.id == id else { return self }
        var c = self
        c.savedURL = other.savedURL
        c.staleSavedURL = other.staleSavedURL
        return c
    }

    /// The file name the user last saw for this capture, if it was saved.
    var savedName: String? {
        (savedURL ?? staleSavedURL)?.lastPathComponent
    }

    /// The size in points, `pixelSize / scale`.
    var pointSize: CGSize {
        guard scale > 0 else { return pixelSize }
        return CGSize(width: pixelSize.width / scale, height: pixelSize.height / scale)
    }
}

/// An image straight from the capturer, with its pixels-per-point scale.
struct CapturedImage {
    let image: CGImage
    let scale: CGFloat
}

struct WindowInfo: Equatable {
    let id: CGWindowID
    /// Global AppKit points.
    let frame: CGRect
    let appName: String
    let title: String
}

enum CaptureError: Error, Equatable {
    case permissionDenied
    case displayNotFound
    case windowNotFound
    case failed(String)
}

extension CaptureError: LocalizedError {
    var errorDescription: String? {
        switch self {
        case .permissionDenied: return String(localized: .errorPermissionDenied)
        case .displayNotFound: return String(localized: .errorDisplayNotFound)
        case .windowNotFound: return String(localized: .errorWindowNotFound)
        case .failed(let message): return message
        }
    }
}
