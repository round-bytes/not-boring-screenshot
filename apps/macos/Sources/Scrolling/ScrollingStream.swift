import CoreMedia
import ScreenCaptureKit

/// A piece of a display on whole pixels, so that a frame of it has the
/// screen's own.
struct PixelPiece: Equatable {
    /// In the display's own points, from its upper left corner.
    let rect: CGRect
    let width: Int, height: Int

    /// `rect` and `screenFrame` are in global AppKit points.
    init(of rect: CGRect, screenFrame: CGRect, scale: CGFloat) {
        let local = Geometry.displayLocalRect(fromGlobal: rect, screenFrame: screenFrame)
        (width, height) = Geometry.pixelSize(points: local.size, scale: scale)
        self.rect = CGRect(x: (local.minX * scale).rounded() / scale, y: (local.minY * scale).rounded() / scale,
                           width: CGFloat(width) / scale, height: CGFloat(height) / scale)
    }
}

extension StreamSource {
    /// For stitching: no pointer, no sound, and as many frames as the screen
    /// draws: a flick on a trackpad passes most of a small area in a thirtieth
    /// of a second.
    static func configuration(of piece: PixelPiece, in colorSpace: CGColorSpace) -> SCStreamConfiguration {
        let configuration = SCStreamConfiguration()
        configuration.width = piece.width
        configuration.height = piece.height
        configuration.sourceRect = piece.rect
        configuration.captureResolution = .best
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: 60)
        configuration.pixelFormat = kCVPixelFormatType_32BGRA
        if let name = colorSpace.name { configuration.colorSpaceName = name }
        configuration.queueDepth = 3
        configuration.showsCursor = false
        configuration.capturesAudio = false
        // A page's own list or menu opens over it in one.
        if #available(macOS 14.2, *) { configuration.includeChildWindows = false }
        return configuration
    }
}

extension ScreenSources: ScrollingSourceMaking {
    func source(rect: CGRect, displayID: CGDirectDisplayID) async throws -> ScrollingSource {
        try await SCKScreenCapturer.withPermission {
            let content = try await SCKScreenCapturer.shareableContent()
            var filter = try await displayFilter(displayID, content: content)
            guard let frame = await MainActor.run(body: { displays.frame(for: displayID) }) else { throw CaptureError.displayNotFound }
            let scale = CGFloat(filter.pointPixelScale), piece = PixelPiece(of: rect, screenFrame: frame, scale: scale)
            if let scrolled = await scrolledFilter(displayID, piece: piece, content: content) { filter = scrolled }
            let colorSpace = ScrollingSource.colorSpace(for: CGDisplayCopyColorSpace(displayID))
            return ScrollingSource(frames: StreamSource(filter: filter, configuration: StreamSource.configuration(of: piece, in: colorSpace)),
                                   width: piece.width, height: piece.height, scale: scale, colorSpace: colorSpace)
        }
    }

    /// The scrolled window and what is behind it; nil when there is none, as
    /// on the desktop.
    private func scrolledFilter(_ displayID: CGDirectDisplayID, piece: PixelPiece, content: SCShareableContent) async -> SCContentFilter? {
        guard let display = content.displays.first(where: { $0.displayID == displayID }) else { return nil }
        let kept = await SCKScreenCapturer.keptOwnWindowIDs()
        let area = piece.rect.offsetBy(dx: display.frame.minX, dy: display.frame.minY)
        guard let shown = ScrolledWindow.andBehind(in: area, of: ScrolledWindow.listed(keptOwn: kept)) else { return nil }
        let left = CaptureExclusions(windows: SCKScreenCapturer.listed(content), ownApp: SCKScreenCapturer.ownBundleID, keptOwn: kept,
                                     hidesDesktopIcons: await hidesDesktopIcons())
        let allowed = Set(left.remaining(of: SCKScreenCapturer.listed(content)).map(\.id)).intersection(shown)
        // Without the scrolled window itself there is nothing to show.
        guard let scrolled = shown.first, allowed.contains(scrolled) else { return nil }
        return SCContentFilter(display: display, including: content.windows.filter { allowed.contains($0.windowID) })
    }
}
