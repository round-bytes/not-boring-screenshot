import AppKit
import Combine
import CoreMedia

enum ScrollingState: Equatable {
    case idle
    /// Asked for; the stream does not run yet.
    case starting
    case capturing, finishing
}

/// What the user can do now.
enum ScrollingHint: CaseIterable {
    case scroll
    /// The last frame has nothing in common with what is stitched, or too
    /// little to say where it belongs.
    case lost, uncertain
    /// It has been one of the two for a while.
    case stuck
    /// As long as a capture can get.
    case full
}

/// What is stitched so far, small.
struct ScrollingPreview {
    let image: CGImage
    /// The way it grows.
    let axis: Axis
}

/// Everything a scrolling capture is made from.
struct ScrollingSource {
    let frames: FrameSource
    /// Of every frame, in pixels.
    let width: Int, height: Int
    /// Pixels per point.
    let scale: CGFloat
    let colorSpace: CGColorSpace

    /// The one the frames are asked for in. A display's own space may have no
    /// name to ask by, and what is not asked for is not known.
    static func colorSpace(for display: CGColorSpace) -> CGColorSpace {
        CGColorSpace(name: display.isWideGamutRGB ? CGColorSpace.displayP3 : CGColorSpace.sRGB)!
    }
}

protocol ScrollingSourceMaking {
    /// `rect` is in global AppKit points.
    func source(rect: CGRect, displayID: CGDirectDisplayID) async throws -> ScrollingSource
}

/// One scrolling capture at a time, from the chosen area to the picture: the
/// frames of the area, stitched while its content is scrolled.
///
/// However it ends (Done, an error, sleep, a display that goes away), what
/// was stitched is the result. Only Cancel leaves nothing.
@MainActor
final class ScrollingSession: ObservableObject {
    @Published private(set) var state = ScrollingState.idle
    @Published private(set) var hint = ScrollingHint.scroll
    /// Along the direction of scrolling, in pixels.
    @Published private(set) var length = 0
    /// nil until it is more than the area as it was at the start.
    @Published private(set) var preview: ScrollingPreview?
    /// One sentence for the user.
    var onNotice: ((String) -> Void)?
    /// What came of each frame.
    var onPush: ((Push) -> Void)?

    /// The most a capture can be long, in pixels: the editor's largest canvas.
    static let longest: UInt32 = 16_384
    /// How long nothing can be placed before the user is told what to do.
    private static let stuckAfter: TimeInterval = 2

    private enum End: Equatable {
        case done, cancelled, interrupted(RecordingEnd)
    }

    private let sources: ScrollingSourceMaking
    private let watch: RecordingWatching
    private let makeStitcher: (_ width: UInt32, _ height: UInt32, _ maxLength: UInt32) throws -> StitcherHandleProtocol
    private let now: () -> TimeInterval
    /// How long Done waits for the first picture.
    private let patience: Duration
    /// Tells this capture's news from an earlier one's.
    private var id = 0
    /// Why the capture ends: the first reason counts.
    private var end: End?
    private var untilEnd: CheckedContinuation<Void, Never>?
    /// Since when nothing could be placed.
    private var strayedAt: TimeInterval?

    init(sources: ScrollingSourceMaking, watch: RecordingWatching,
         makeStitcher: @escaping (UInt32, UInt32, UInt32) throws -> StitcherHandleProtocol = { try StitcherHandle(width: $0, height: $1, maxLength: $2) },
         now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }, patience: Duration = .seconds(1)) {
        self.sources = sources
        self.watch = watch
        self.makeStitcher = makeStitcher
        self.now = now
        self.patience = patience
    }

    /// Captures `rect` (global AppKit points) until it is done and returns
    /// the picture; nil when nothing is to be kept. Throws when it cannot
    /// start, and does nothing while another capture goes on.
    func capture(_ rect: CGRect, on displayID: CGDirectDisplayID) async throws -> CapturedImage? {
        guard state == .idle else { return nil }
        id += 1
        (state, hint, length, preview) = (.starting, .scroll, 0, nil)
        (end, strayedAt) = (nil, nil)
        defer {
            watch.stop()
            (state, preview) = (.idle, nil)
        }
        let source = try await sources.source(rect: rect, displayID: displayID)
        let pump = FramePump(try stitcher(for: source), width: source.width, height: source.height, colorSpace: source.colorSpace, now: now)
        connect(source.frames, to: pump)
        watch.watch(.area(rect: rect, displayID: displayID)) { [weak self, id] in self?.end(.interrupted($0), of: id) }
        if end != .cancelled { try await source.frames.start() }
        if end == nil { state = .capturing }
        await untilEnded()
        if end == .done { await firstFrame(of: pump) }
        if end == .cancelled { pump.close() }
        await source.frames.stop()
        guard end != .cancelled else { return nil }
        return result(await pump.finish()).map { CapturedImage(image: $0, scale: source.scale) }
    }

    /// Keeps what is stitched.
    func done() { end(.done, of: id) }

    /// Keeps nothing.
    func cancel() { end(.cancelled, of: id) }

    // MARK: Starting

    private func stitcher(for source: ScrollingSource) throws -> StitcherHandleProtocol {
        do {
            return try makeStitcher(UInt32(source.width), UInt32(source.height), Self.longest)
        } catch {
            throw CaptureError.failed("The area is too large for a scrolling capture.")
        }
    }

    private func connect(_ frames: FrameSource, to pump: FramePump) {
        let id = id
        frames.onVideo = { [weak pump] in pump?.take($0) }
        frames.onStopped = { [weak self] error in
            // Without an error the user ended it, in the system's menu.
            let end = error.map { End.interrupted(.failed($0.localizedDescription)) } ?? .done
            Self.onMain { self?.end(end, of: id) }
        }
        pump.onPush = { [weak self] push, length in Self.onMain { self?.pushed(push, length: length, of: id) } }
        pump.onPreview = { [weak self] preview in Self.onMain { if self?.isGoingOn(id) == true { self?.preview = preview } } }
        pump.onFailure = { [weak self] error in Self.onMain { self?.end(.interrupted(.failed(error.localizedDescription)), of: id) } }
    }

    /// In the order it is called in.
    private nonisolated static func onMain(_ work: @escaping @MainActor () -> Void) {
        DispatchQueue.main.async { MainActor.assumeIsolated(work) }
    }

    // MARK: Going on

    private func isGoingOn(_ id: Int) -> Bool { id == self.id && (state == .starting || state == .capturing) }

    private func pushed(_ push: Push, length: Int, of id: Int) {
        guard isGoingOn(id) else { return }
        if self.length != length { self.length = length }
        let hint = hint(after: push)
        if self.hint != hint { self.hint = hint }
        if push == .full { onNotice?("This is the longest capture the app can keep. Press Done to keep it.") }
        onPush?(push)
    }

    private func hint(after push: Push) -> ScrollingHint {
        switch push {
        case .full: return .full
        case .first, .appended, .revisited:
            strayedAt = nil
            return .scroll
        case .noMotion:
            strayedAt = nil
            return hint == .stuck ? .stuck : .scroll
        case .lost, .ambiguous:
            let since = strayedAt ?? now()
            strayedAt = since
            if hint == .stuck || now() - since >= Self.stuckAfter { return .stuck }
            return push == .lost ? .lost : .uncertain
        }
    }

    // MARK: Ending

    private func end(_ end: End, of id: Int) {
        guard isGoingOn(id), self.end == nil else { return }
        self.end = end
        state = .finishing
        untilEnd?.resume()
        untilEnd = nil
    }

    private func untilEnded() async {
        guard end == nil else { return }
        await withCheckedContinuation { untilEnd = $0 }
    }

    /// The first picture comes a moment after the stream starts.
    private func firstFrame(of pump: FramePump) async {
        let clock = ContinuousClock(), limit = clock.now + patience
        while !pump.hasFrame, clock.now < limit { try? await clock.sleep(for: .milliseconds(10)) }
    }

    /// The picture that is kept, and one notice about what is wrong with it.
    private func result(_ outcome: FramePump.Outcome) -> CGImage? {
        switch outcome {
        case .picture(let image):
            if case .interrupted(let reason) = end, let notice = reason.notice(of: "scrolling capture") { onNotice?(notice) }
            return image
        case .firstFrame(let image):
            onNotice?("The scrolling capture failed. Only the area as it was at the start could be kept.")
            return image
        case .nothing:
            onNotice?("Nothing was captured. No picture of the area arrived.")
            return nil
        }
    }
}
