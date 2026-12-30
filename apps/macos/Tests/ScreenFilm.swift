import AVFoundation
import ScreenCaptureKit
import XCTest
@testable import NotBoringScreenshot

/// A film of the screen, made with the app's own recorder, for a look by eye.
@MainActor
final class ScreenFilm {
    private let source: StreamSource, writer: MovieWriter

    /// The whole screen with every window, ours too.
    convenience init(of display: CGDirectDisplayID, to url: URL) async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        try await self.init(SCContentFilter(display: try XCTUnwrap(content.displays.first { $0.displayID == display }), excludingWindows: []), to: url)
    }

    /// This process's windows and nobody else's, those yet to open too.
    /// `area` is in points from the display's upper left corner.
    convenience init(ofOurWindowsIn area: CGRect, on display: CGDirectDisplayID, to url: URL) async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let us = try XCTUnwrap(content.applications.first { $0.processID == ProcessInfo.processInfo.processIdentifier }, "no window of ours is open")
        let filter = SCContentFilter(display: try XCTUnwrap(content.displays.first { $0.displayID == display }), including: [us], exceptingWindows: [])
        try await self.init(filter, area: area, to: url)
    }

    private init(_ filter: SCContentFilter, area: CGRect? = nil, to url: URL) async throws {
        try? FileManager.default.removeItem(at: url)
        let configuration = SCStreamConfiguration(), shown = area?.size ?? filter.contentRect.size
        let size = CGSize(width: shown.width * 2, height: shown.height * 2)
        if let area { configuration.sourceRect = area }
        configuration.showsCursor = area == nil
        (configuration.width, configuration.height) = (Int(size.width), Int(size.height))
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: 30)
        configuration.pixelFormat = kCVPixelFormatType_32BGRA
        source = StreamSource(filter: filter, configuration: configuration)
        let writer = try MovieWriter(url: url, size: size, fps: 30, sounds: [], isMono: false, now: { CMClockGetTime(CMClockGetHostTimeClock()) })
        self.writer = writer
        source.onVideo = { writer.append(video: $0) }
        try await source.start()
    }

    func end() async throws {
        await source.stop()
        _ = try await writer.finish()
    }
}
