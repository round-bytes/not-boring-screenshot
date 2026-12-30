import AppKit
import Combine
import CoreMedia

/// Why a recording ended.
enum RecordingEnd: Equatable {
    /// Stop, in the app or in the system's own menu.
    case stopped
    case displayGone, windowClosed, sleep
    case failed(String)

    /// What was being taken when it ended.
    enum Subject { case recording, scrollingCapture }

    /// What to tell the user, whose recording was kept.
    var notice: String? { notice(of: .recording) }

    /// Each subject has whole sentences of its own, so they can be translated.
    func notice(of subject: Subject) -> String? {
        let scrolling = subject == .scrollingCapture
        switch self {
        case .stopped:
            return nil
        case .displayGone:
            return String(localized: scrolling ? .endedDisplayGoneScrolling : .endedDisplayGoneRecording)
        case .windowClosed:
            return String(localized: scrolling ? .endedWindowClosedScrolling : .endedWindowClosedRecording)
        case .sleep:
            return String(localized: scrolling ? .endedSleepScrolling : .endedSleepRecording)
        case .failed(let reason):
            return String(localized: scrolling ? .endedEarlyScrolling(reason: reason) : .endedEarlyRecording(reason: reason))
        }
    }
}

/// The pictures and sound of what is being recorded. The callbacks come on
/// a thread of the source's own.
protocol FrameSource: AnyObject {
    var onVideo: ((CMSampleBuffer) -> Void)? { get set }
    var onAudio: ((CMSampleBuffer) -> Void)? { get set }
    /// The source ended by itself; nil when the user ended it in the
    /// system's menu.
    var onStopped: ((Error?) -> Void)? { get set }
    /// The system's Presenter Overlay went on or off.
    var onPresenterOverlay: ((Bool) -> Void)? { get set }
    func start() async throws
    func stop() async
}

/// Finds a target and makes its source.
protocol FrameSourceMaking {
    func source(for target: RecordingTarget, options: RecordingOptions) async throws -> (FrameSource, MovieSize)
}

/// Watches what a recording depends on, and keeps the Mac awake for it.
@MainActor
protocol RecordingWatching: AnyObject {
    func watch(_ target: RecordingTarget, onEnd: @escaping (RecordingEnd) -> Void)
    func stop()
}

/// One recording at a time, from the request to the finished capture.
///
/// However it ends (Stop, an error, sleep, a display or window that goes
/// away, quitting), what was recorded becomes a capture. Only Discard,
/// Restart and a file that cannot be written leave nothing behind.
@MainActor
final class RecordingSession: ObservableObject {
    @Published private(set) var state: RecordingState = .idle
    /// Recorded time, without the pauses.
    @Published private(set) var elapsed: TimeInterval = 0
    /// The movie, and what it was recorded for: a GIF is made from it.
    var onFinished: ((Capture, MediaType) -> Void)?
    /// One sentence for the user.
    var onNotice: ((String) -> Void)?
    /// The window in front as a recording begins, for its name.
    var frontWindow: () -> CaptureSource? = { nil }
    var onPresenterOverlay: ((Bool) -> Void)?
    /// How loud the microphone is, 0 to 1, a few times a second.
    var onMicrophoneLevel: ((Float) -> Void)?

    /// What is being recorded now.
    var target: RecordingTarget? { run?.target }
    var writer: MovieWriter? { run?.writer }

    private final class Run {
        let id = UUID(), createdAt = Date()
        /// What the user calls this recording: kept when it is restarted.
        let recording: UUID
        let target: RecordingTarget, options: RecordingOptions
        /// What it is recorded for.
        let media: MediaType
        let source: FrameSource, writer: MovieWriter, size: MovieSize, url: URL
        /// While it listens.
        var microphone: MicrophoneListening?
        var clicks = ClickTrack()
        /// The window in front when it began.
        var front: CaptureSource?

        init(_ recording: UUID, target: RecordingTarget, options: RecordingOptions, media: MediaType, source: FrameSource, size: MovieSize,
             store: CaptureStore, now: @escaping () -> CMTime) throws {
            self.recording = recording
            (self.target, self.options, self.media, self.source, self.size) = (target, options, media, source, size)
            url = store.newFileURL(id: id, media: .video)
            writer = try MovieWriter(url: url, size: size.pixels, fps: options.fps, sounds: options.sounds, isMono: options.isMono, now: now)
        }
    }

    private let store: CaptureStore
    private let sources: FrameSourceMaking
    private let microphones: MicrophoneProviding
    private let watch: RecordingWatching
    private let ticker: Ticking
    private let now: () -> CMTime
    private var run: Run?
    /// While a recording is being started, or thrown away and started again:
    /// whatever is to end it waits for this, or it would end nothing.
    private var starting: Task<Void, Never>?
    /// While one is being ended.
    private var ending: Task<Void, Never>?

    init(store: CaptureStore, sources: FrameSourceMaking, microphones: MicrophoneProviding, watch: RecordingWatching, ticker: Ticking,
         now: @escaping () -> CMTime = { CMClockGetTime(CMClockGetHostTimeClock()) }) {
        self.store = store
        self.sources = sources
        self.microphones = microphones
        self.watch = watch
        self.ticker = ticker
        self.now = now
    }

    // MARK: Requests

    /// Starts recording; a request while something is being recorded stops
    /// that instead.
    func start(_ target: RecordingTarget, _ options: RecordingOptions, as media: MediaType = .video) async {
        guard state == .idle else { return await stop() }
        await begin(target, options, media)
    }

    func togglePause() {
        switch state {
        case .recording:
            run?.writer.pause()
            state = .paused
        case .paused:
            run?.writer.resume()
            state = .recording
        case .idle, .starting, .finishing: return
        }
        showTime()
    }

    /// Throws away what was recorded and starts again, with no countdown.
    func restart() async {
        guard state == .recording || state == .paused, let run else { return }
        ticker.stop()
        await begin(run.target, run.options, run.media, replacing: run)
    }

    func stop() async { await end(.stopped) }

    func discard() async {
        await waitUntilStarted()
        guard let run else { return }
        await conclude {
            await self.drop(run)
            self.state = .idle
        }
    }

    // MARK: Starting

    private func begin(_ target: RecordingTarget, _ options: RecordingOptions, _ media: MediaType, replacing old: Run? = nil) async {
        state = .starting
        elapsed = 0
        let task = Task {
            if let old { await self.drop(old) }
            await self.open(old?.recording ?? UUID(), target, options, media)
            self.starting = nil
        }
        starting = task
        await task.value
    }

    private func waitUntilStarted() async {
        while let starting { await starting.value }
    }

    private func open(_ recording: UUID, _ target: RecordingTarget, _ options: RecordingOptions, _ media: MediaType) async {
        var opened: Run?
        do {
            let (source, size) = try await sources.source(for: target, options: options)
            let run = try Run(recording, target: target, options: options, media: media, source: source, size: size, store: store, now: now)
            run.front = frontWindow()
            opened = run
            connect(run)
            // First, so that nothing said at the start is missing.
            await listen(for: run)
            try await source.start()
            self.run = run
            state = .recording
            watch.watch(target) { [weak self] in self?.ended($0) { $0.recording == recording } }
            ticker.start { [weak self] in self?.showTime() }
        } catch {
            if let opened { await drop(opened) }
            // It goes on through a restart.
            watch.stop()
            state = .idle
            onNotice?(String(localized: .errorRecordingNotStarted(error: error.localizedDescription)))
        }
    }

    private func connect(_ run: Run) {
        let writer = run.writer, id = run.id, recording = run.recording
        run.source.onVideo = { writer.append(video: $0) }
        run.source.onAudio = { writer.append(audio: $0, from: .computer) }
        run.source.onPresenterOverlay = { [weak self] isOn in
            Task { @MainActor in self?.onPresenterOverlay?(isOn) }
        }
        run.source.onStopped = { [weak self] error in
            Task { @MainActor in
                // An error is this stream's own; the user means the recording.
                if let error {
                    self?.ended(.failed(error.localizedDescription)) { $0.id == id }
                } else {
                    self?.ended(.stopped) { $0.recording == recording }
                }
            }
        }
        writer.onFailure = { [weak self] error in
            Task { @MainActor in self?.ended(.failed(error.localizedDescription)) { $0.id == id } }
        }
    }

    /// Starts the microphone, if one is wanted. Without it a recording is
    /// still worth having: it goes on, and says what is missing.
    private func listen(for run: Run) async {
        guard run.options.recordsMicrophone else { return }
        let writer = run.writer, id = run.id
        let meter = MicrophoneMeter()
        let microphone = microphones.microphone(run.options.microphoneID, onAudio: { [weak self] sample in
            writer.append(audio: sample, from: .microphone)
            guard let reading = meter.take(sample) else { return }
            Task { @MainActor in self?.heard(reading, run: id) }
        }, onLost: { [weak self] in
            Task { @MainActor in await self?.lostMicrophone(run: id) }
        })
        do {
            try await microphone.start()
            run.microphone = microphone
        } catch {
            writer.endSound(from: .microphone)
            onNotice?(String(localized: .recordingMicrophoneFailed(error: error.localizedDescription)))
        }
    }

    private func heard(_ reading: MicrophoneMeter.Reading, run id: UUID) {
        guard run?.id == id, state == .recording || state == .paused else { return }
        onMicrophoneLevel?(reading.level)
        if reading.isSilentFromTheStart { onNotice?(String(localized: .recordingMicrophoneSilent)) }
    }

    /// The microphone of the recording `id` was disconnected or gave up.
    private func lostMicrophone(run id: UUID) async {
        await waitUntilStarted()
        guard let run, run.id == id, let microphone = run.microphone else { return }
        run.microphone = nil
        run.writer.endSound(from: .microphone)
        onNotice?(String(localized: .recordingMicrophoneDisconnected))
        await microphone.stop()
    }

    /// A click at `point` of the picture (0 to 1 from its lower left
    /// corner), for the video editor.
    func noteClick(at point: CGPoint) {
        guard state == .recording, let run, (0...1).contains(point.x), (0...1).contains(point.y) else { return }
        run.clicks.clicks.append(ClickTrack.Click(time: run.writer.recordedTime, x: point.x, y: point.y))
    }

    /// Where the pointer is, as `noteClick`; outside the picture too.
    func notePointer(at point: CGPoint, pointsWide: CGFloat) {
        guard state == .recording, let run else { return }
        run.clicks.pointsWide = pointsWide
        run.clicks.pointer.append(ClickTrack.Click(time: run.writer.recordedTime, x: point.x, y: point.y))
    }

    /// What the pointer looks like now.
    func notePointer(shape: PointerShape) {
        guard state == .recording, let run else { return }
        run.clicks.note(shape, at: run.writer.recordedTime)
    }

    private func showTime() {
        guard let writer = run?.writer else { return }
        elapsed = writer.recordedTime
        writer.keepUp()
    }

    // MARK: Ending

    /// Something other than the app's own controls ended a recording: the
    /// one going on, if `isMeant` says so.
    private func ended(_ end: RecordingEnd, _ isMeant: @escaping (Run) -> Bool) {
        Task {
            await waitUntilStarted()
            guard let run, isMeant(run) else { return }
            await self.end(end)
        }
    }

    private func end(_ end: RecordingEnd) async {
        await waitUntilStarted()
        guard let run else { return await waitUntilEnded() }
        await conclude { await self.finish(run, end) }
    }

    /// Runs `work` as the one way this recording ends; a second end waits
    /// for the first.
    private func conclude(_ work: @escaping () async -> Void) async {
        guard ending == nil else { return await waitUntilEnded() }
        // The controls go before the wait for the encoder.
        state = .finishing
        ticker.stop()
        watch.stop()
        let task = Task {
            await work()
            self.ending = nil
        }
        ending = task
        await task.value
    }

    private func waitUntilEnded() async { await ending?.value }

    private func finish(_ run: Run, _ end: RecordingEnd) async {
        await halt(run)
        do {
            let duration = try await run.writer.finish()
            run.clicks.write(beside: run.url)
            // Without it the recording keeps a track for each sound.
            var notMerged: Error?
            if run.options.mergesSound && run.options.sounds.count > 1 {
                do { try await MovieExporter.mergeSound(in: run.url, isMono: run.options.isMono) } catch { notMerged = error }
            }
            // Without it the recording is kept all the same, without a pointer.
            var lacksPointer: Error?
            if run.options.addsPointerAfter {
                do { try await PointerTake.draw(into: run.url, track: run.clicks) } catch { lacksPointer = error }
            }
            close()
            onFinished?(capture(of: run, duration: duration), run.media)
            if let notMerged { onNotice?(String(localized: .recordingSoundNotMerged(error: notMerged.localizedDescription))) }
            if let lacksPointer { onNotice?(String(localized: .recordingPointerNotDrawn(error: lacksPointer.localizedDescription))) }
            if let notice = end.notice { onNotice?(notice) }
        } catch {
            close()
            onNotice?(String(localized: .errorRecordingNotKept(error: error.localizedDescription)))
        }
    }

    /// Stops the pictures and the sound.
    private func halt(_ run: Run) async {
        // The movie ends now, however long they take to stop.
        run.writer.pause()
        // One that is lost from here on is no news.
        let microphone = run.microphone
        run.microphone = nil
        await run.source.stop()
        await microphone?.stop()
    }

    private func drop(_ run: Run) async {
        await halt(run)
        await run.writer.cancel()
        self.run = nil
        elapsed = 0
    }

    private func close() {
        run = nil
        elapsed = 0
        state = .idle
    }

    private func capture(of run: Run, duration: TimeInterval) -> Capture {
        var rect: CGRect?
        if case .area(let area, _) = run.target { rect = area }
        return Capture(id: run.id, fileURL: run.url, pixelSize: run.size.pixels, scale: run.size.scale, kind: .recording, screenRect: rect,
                       displayID: run.target.displayID ?? CGMainDisplayID(), createdAt: run.createdAt, savedURL: nil, media: .video,
                       duration: duration, source: run.front)
    }
}
