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
    var onPresenterOverlay: ((Bool) -> Void)?
    /// For a recorded window that is taken off its display: where its upper
    /// left corner is now, and nil while it is not on the screen.
    private let origin: (() -> CGPoint?)?
    private var follower: DispatchSourceTimer?

    init(filter: SCContentFilter, configuration: SCStreamConfiguration, following origin: (() -> CGPoint?)? = nil) {
        self.filter = filter
        self.configuration = configuration
        self.origin = origin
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
        follow()
    }

    /// Moves the piece of the display that is taken along with the window.
    private func follow() {
        guard let origin else { return }
        let timer = DispatchSource.makeTimerSource(queue: pictures)
        timer.schedule(deadline: .now(), repeating: .milliseconds(33))
        timer.setEventHandler { [weak self] in
            guard let self, let stream = self.stream, let now = origin(), now != self.configuration.sourceRect.origin else { return }
            self.configuration.sourceRect.origin = now
            stream.updateConfiguration(self.configuration) { _ in }
        }
        follower = timer
        timer.resume()
    }

    func stop() async {
        guard let stream else { return }
        self.stream = nil
        follower?.cancel()
        follower = nil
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

    func outputVideoEffectDidStart(for stream: SCStream) { onPresenterOverlay?(true) }
    func outputVideoEffectDidStop(for stream: SCStream) { onPresenterOverlay?(false) }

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
            case .window(let window) where options.includesOverlays:
                return try await windowWithOverlays(window.id, content: content, options: options)
            case .window(let window):
                guard let window = content.windows.first(where: { $0.windowID == window.id }) else { throw CaptureError.windowNotFound }
                filter = SCContentFilter(desktopIndependentWindow: window)
                size = MovieSize(points: filter.contentRect.size, displayScale: CGFloat(filter.pointPixelScale), options: options)
            case .display(let id):
                filter = try await displayFilter(id, content: content, options: options)
                size = MovieSize(points: filter.contentRect.size, displayScale: CGFloat(filter.pointPixelScale), options: options)
                origin = .zero
            case .area(let rect, let id):
                filter = try await displayFilter(id, content: content, options: options)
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

    /// A window with the rings, keys and camera over it: those windows of the
    /// display and no others, cut to the window, which the cut follows.
    private func windowWithOverlays(_ id: CGWindowID, content: SCShareableContent, options: RecordingOptions) async throws -> (FrameSource, MovieSize) {
        guard let window = content.windows.first(where: { $0.windowID == id }) else { throw CaptureError.windowNotFound }
        let middle = CGPoint(x: window.frame.midX, y: window.frame.midY)
        guard let display = content.displays.first(where: { $0.frame.contains(middle) }) ?? content.displays.first else { throw CaptureError.displayNotFound }
        let made = await MainActor.run { CaptureVisibility.capturedWindowIDs(among: NSApp.windows.filter { $0 is MadeForRecordings }) }
        let filter = SCContentFilter(display: display, including: [window] + content.windows.filter { made.contains($0.windowID) })
        let size = MovieSize(points: window.frame.size, displayScale: CGFloat(filter.pointPixelScale), options: options)
        // Both frames are measured from the top of the main display.
        let corner = display.frame.origin
        let configuration = StreamSource.configuration(for: size, origin: CGPoint(x: window.frame.minX - corner.x, y: window.frame.minY - corner.y),
                                                       options: options)
        if #available(macOS 14.2, *) { configuration.includeChildWindows = true }
        return (StreamSource(filter: filter, configuration: configuration) {
            Self.corner(of: id).map { CGPoint(x: $0.x - corner.x, y: $0.y - corner.y) }
        }, size)
    }

    /// The window's upper left corner, measured from the top of the main
    /// display; nil while it is not on the screen.
    private static func corner(of id: CGWindowID) -> CGPoint? {
        let list = CGWindowListCopyWindowInfo(.optionIncludingWindow, id) as? [[String: Any]]
        guard let window = list?.first, window[kCGWindowIsOnscreen as String] as? Bool == true,
              let bounds = window[kCGWindowBounds as String] as? NSDictionary else { return nil }
        return CGRect(dictionaryRepresentation: bounds)?.origin
    }

    func displayFilter(_ id: CGDirectDisplayID, content: SCShareableContent, options: RecordingOptions = RecordingOptions()) async throws -> SCContentFilter {
        guard let display = content.displays.first(where: { $0.displayID == id }) else { throw CaptureError.displayNotFound }
        let left = CaptureExclusions(recording: SCKScreenCapturer.listed(content), ownApp: SCKScreenCapturer.ownBundleID,
                                     keptOwn: await SCKScreenCapturer.keptOwnWindowIDs(), hidesDesktopIcons: await hidesDesktopIcons(),
                                     hidesNotifications: options.hidesNotifications)
        return SCKScreenCapturer.filter(display, leavingOut: left, content: content)
    }
}
