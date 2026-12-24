import AppKit
import CoreMedia
import os
import ScreenCaptureKit

/// The screen's pictures and what the Mac plays, through ScreenCaptureKit.
final class StreamSource: NSObject, FrameSource, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    var onVideo: ((CMSampleBuffer) -> Void)?
    var onAudio: ((CMSampleBuffer) -> Void)?
    var onStopped: ((Error?) -> Void)?

    private let filter: SCContentFilter
    private let configuration: SCStreamConfiguration
    private let pictures = DispatchQueue(label: "com.roundbytes.notboringscreenshot.stream", qos: .userInteractive)
    private let sound = DispatchQueue(label: "com.roundbytes.notboringscreenshot.stream.sound", qos: .userInteractive)
    private var stream: SCStream?

    init(filter: SCContentFilter, configuration: SCStreamConfiguration) {
        self.filter = filter
        self.configuration = configuration
    }

    /// `origin` is the upper left corner of the piece of the display to
    /// record, in the display's own points; nil records the whole target.
    static func configuration(for size: MovieSize, origin: CGPoint?, options: RecordingOptions) -> SCStreamConfiguration {
        let configuration = SCStreamConfiguration()
        configuration.width = size.width
        configuration.height = size.height
        if let origin { configuration.sourceRect = CGRect(origin: origin, size: size.points) }
        configuration.captureResolution = .best
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(options.fps))
        configuration.pixelFormat = kCVPixelFormatType_32BGRA
        configuration.colorSpaceName = CGColorSpace.sRGB
        configuration.queueDepth = 5
        configuration.showsCursor = options.showsCursor
        configuration.capturesAudio = options.recordsComputerAudio
        configuration.excludesCurrentProcessAudio = true
        configuration.sampleRate = SoundTrack.rate
        configuration.channelCount = 2
        // A movie has no transparency for a shadow to fade into.
        configuration.ignoreShadowsSingleWindow = true
        return configuration
    }

    func start() async throws {
        let stream = SCStream(filter: filter, configuration: configuration, delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: pictures)
        if configuration.capturesAudio { try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: sound) }
        self.stream = stream
        try await stream.startCapture()
    }

    func stop() async {
        guard let stream else { return }
        self.stream = nil
        // One that ended by itself cannot be stopped again.
        try? await stream.stopCapture()
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        switch type {
        case .screen: onVideo?(sampleBuffer)
        case .audio: onAudio?(sampleBuffer)
        default: break
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        let isUser = (error as NSError).domain == SCStreamErrorDomain && (error as NSError).code == SCStreamError.Code.userStopped.rawValue
        onStopped?(isUser ? nil : error)
    }
}

/// Finds what is to be recorded on the screen and sets a stream up for it.
///
/// This app is left out of a display's recording as a whole, except the
/// windows screenshots show as well: whatever it opens meanwhile (a
/// thumbnail, a notice) cannot get into the picture.
struct ScreenSources: FrameSourceMaking {
    /// Read when a recording starts.
    let hidesDesktopIcons: @MainActor () -> Bool
    var displays: DisplayIdentifying = SystemDisplays()
    private let log = Logger(subsystem: "com.roundbytes.notboringscreenshot", category: "recording")

    func source(for target: RecordingTarget, options: RecordingOptions) async throws -> (FrameSource, MovieSize) {
        try await SCKScreenCapturer.withPermission {
            let content = try await contentWithOwnWindows()
            let filter: SCContentFilter, size: MovieSize
            var origin: CGPoint?
            switch target {
            case .window(let window):
                guard let window = content.windows.first(where: { $0.windowID == window.id }) else { throw CaptureError.windowNotFound }
                filter = SCContentFilter(desktopIndependentWindow: window)
                size = MovieSize(points: filter.contentRect.size, displayScale: CGFloat(filter.pointPixelScale), options: options)
            case .display(let id):
                filter = try await displayFilter(id, content: content)
                size = MovieSize(points: filter.contentRect.size, displayScale: CGFloat(filter.pointPixelScale), options: options)
                origin = .zero
            case .area(let rect, let id):
                filter = try await displayFilter(id, content: content)
                guard let frame = await MainActor.run(body: { displays.frame(for: id) }) else { throw CaptureError.displayNotFound }
                let local = Geometry.displayLocalRect(fromGlobal: rect, screenFrame: frame), scale = CGFloat(filter.pointPixelScale)
                size = MovieSize(points: local.size, displayScale: scale, options: options)
                // On a whole pixel, or every one of them is a blend of two.
                origin = CGPoint(x: (local.minX * scale).rounded() / scale, y: (local.minY * scale).rounded() / scale)
            }
            return (StreamSource(filter: filter, configuration: StreamSource.configuration(for: size, origin: origin, options: options)), size)
        }
    }

    /// What is on the screen, with the windows this app has just put up for
    /// the recording: one that is not listed now is never in it.
    private func contentWithOwnWindows() async throws -> SCShareableContent {
        let made = await MainActor.run { CaptureVisibility.capturedWindowIDs(among: NSApp.windows.filter { $0 is MadeForRecordings }) }
        let content = try await Self.complete(tries: 6, pause: { try? await Task.sleep(for: .milliseconds(30)) }, SCKScreenCapturer.shareableContent) {
            made.isSubset(of: $0.windows.map(\.windowID))
        }
        let missing = made.subtracting(content.windows.map(\.windowID)).count
        if missing > 0 { log.error("\(missing) of \(made.count) windows made for the recording will not be in it") }
        return content
    }

    /// What `read` returns once `isComplete`; what it returned last when it
    /// never is.
    static func complete<Content>(tries: Int, pause: () async -> Void, _ read: () async throws -> Content,
                                  _ isComplete: (Content) -> Bool) async rethrows -> Content {
        var content = try await read()
        for _ in 1..<tries where !isComplete(content) {
            await pause()
            content = try await read()
        }
        return content
    }

    private func displayFilter(_ id: CGDirectDisplayID, content: SCShareableContent) async throws -> SCContentFilter {
        guard let display = content.displays.first(where: { $0.displayID == id }) else { throw CaptureError.displayNotFound }
        let left = CaptureExclusions(recording: SCKScreenCapturer.listed(content), ownApp: SCKScreenCapturer.ownBundleID,
                                     keptOwn: await SCKScreenCapturer.keptOwnWindowIDs(), hidesDesktopIcons: await hidesDesktopIcons())
        return SCKScreenCapturer.filter(display, leavingOut: left, content: content)
    }
}
