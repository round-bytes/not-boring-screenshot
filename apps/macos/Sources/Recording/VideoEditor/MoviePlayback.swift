import AVFoundation

/// Plays the kept part of a recording, and shows a still of any moment.
@MainActor
final class MoviePlayback {
    let player: AVPlayer
    /// Playing stops at its end.
    var range: TrimRange { didSet { player.currentItem?.forwardPlaybackEndTime = range.timeRange.end } }
    /// Called while it plays, and when it stops at the end.
    var onTime: ((TimeInterval) -> Void)?
    var onPlaying: ((Bool) -> Void)?
    private(set) var time: TimeInterval = 0
    private(set) var isPlaying = false { didSet { if isPlaying != oldValue { onPlaying?(isPlaying) } } }

    /// At the end itself the first picture after it would show.
    private static let beforeEnd: TimeInterval = 0.02
    private var ticks: Any?
    private var ended: NSObjectProtocol?
    /// One seek at a time: while it goes on only the latest is remembered.
    private var isSeeking = false
    private var mixing: Task<Void, Never>?
    private var nextSeek: TimeInterval?

    init(url: URL, range: TrimRange) {
        self.range = range
        let item = AVPlayerItem(url: url)
        item.forwardPlaybackEndTime = range.timeRange.end
        player = AVPlayer(playerItem: item)
        player.actionAtItemEnd = .pause
        ticks = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 30), queue: .main) { [weak self] now in
            MainActor.assumeIsolated { self?.tick(now.seconds) }
        }
        ended = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reachedEnd() }
        }
    }

    /// Of the recorded volume. A player goes no higher than 1, the sound's own
    /// mix does.
    func setVolume(_ volume: Double) {
        player.volume = Float(min(volume, 1))
        mixing?.cancel()
        guard let item = player.currentItem else { return }
        guard volume > 1 else { return item.audioMix = nil }
        mixing = Task {
            guard let sounds = try? await item.asset.loadTracks(withMediaType: .audio), !Task.isCancelled else { return }
            item.audioMix = MovieExporter.mix(of: sounds, volume: volume)
        }
    }

    /// Lets go of the file. Nothing is played after this.
    func end() {
        pause()
        mixing?.cancel()
        if let ticks { player.removeTimeObserver(ticks) }
        if let ended { NotificationCenter.default.removeObserver(ended) }
        ticks = nil
        ended = nil
        player.replaceCurrentItem(with: nil)
    }

    func toggle() { isPlaying ? pause() : play() }

    /// From the start again once it is at the end.
    func play() {
        if time >= range.end - Self.beforeEnd || time < range.start { show(range.start) }
        isPlaying = true
        player.play()
    }

    func pause() {
        player.pause()
        isPlaying = false
    }

    /// Stops, and shows the moment as exactly as the recording allows.
    func show(_ moment: TimeInterval) {
        pause()
        time = moment
        seek(to: moment >= range.end ? max(range.end - Self.beforeEnd, range.start) : moment)
    }

    private func seek(to moment: TimeInterval) {
        guard !isSeeking else { return nextSeek = moment }
        isSeeking = true
        player.seek(to: CMTime(seconds: moment, preferredTimescale: MovieWriter.timescale), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.didSeek() } }
        }
    }

    private func didSeek() {
        isSeeking = false
        guard let next = nextSeek else { return }
        nextSeek = nil
        seek(to: next)
    }

    private func tick(_ now: TimeInterval) {
        // One that is still on its way says where it was.
        guard isPlaying, !isSeeking, now.isFinite else { return }
        time = range.clamp(now)
        onTime?(time)
    }

    private func reachedEnd() {
        guard isPlaying else { return }
        time = range.end
        isPlaying = false
        onTime?(time)
    }
}
