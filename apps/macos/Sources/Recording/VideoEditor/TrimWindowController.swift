import AppKit
import AVFoundation

/// What the Trim window needs of the app.
@MainActor
protocol TrimHost: AnyObject {
    func regularWindowDidOpen()
    func regularWindowDidClose()
    /// The capture's file now holds the trimmed movie.
    func movieDidTrim(_ capture: Capture)
    /// Asks where to save; nil when that is called off.
    func chooseDestination(for capture: Capture) -> URL?
    func put(_ capture: Capture, at destination: URL) throws
    func showError(_ message: String)
}

/// The Trim window: the recording, the strip under it to choose what to
/// keep, and Save As and Done in its title bar. Done puts the kept part in
/// the recording's place; Save As writes it to a file and leaves the
/// recording as it is. Closing the window changes nothing.
@MainActor
final class TrimWindowController: NSWindowController, NSWindowDelegate, NSMenuItemValidation {
    typealias Export = @Sendable (URL, CMTimeRange, Bool, URL, @escaping @Sendable (Double) -> Void) async throws -> Void

    /// Called with the capture, trimmed or as it was.
    var onDone: ((Capture) -> Void)?
    var onClose: (() -> Void)?
    /// Writes the movie; tests replace it.
    var export: Export = { try await MovieExporter.export($0, range: $1, muteAudio: $2, to: $3, progress: $4) }

    private(set) var capture: Capture
    private(set) var range: TrimRange
    /// The recording is being uploaded. Done, which would put the trimmed
    /// movie in the file the upload reads, waits until it ends; Save As
    /// writes another file and stays.
    var isUploading = false {
        didSet { topBar.show(waitsForUpload: isUploading) }
    }
    private(set) var isMuted = false
    let playback: MoviePlayback
    let strip: TrimStrip
    let topBar = TrimTopBar()
    let bottomBar: TrimBottomBar
    private let surface: MovieSurface
    private weak var host: TrimHost?
    private var topBarHeight: NSLayoutConstraint?
    private var work: Task<Void, Never>?
    private var reading: Task<Void, Never>?
    private var isOpen = false

    /// Why Done, the card's Trim and its Upload wait: Done puts the trimmed
    /// movie in the recording's place, while an upload reads that file part
    /// by part.
    static let waitsForUpload = "The recording is being uploaded."
    static let uploadWaitsForTrim = "The trimmed recording is being saved."

    /// How far an arrow key goes: a picture, at 30 a second.
    static let step: TimeInterval = 1 / 30
    private static let minimumSize = NSSize(width: 480, height: 320)

    /// Throws when the file is no movie. `newestOpen` is the frame of the
    /// Trim window opened last, which this one is put beside.
    init(capture: Capture, host: TrimHost?, newestOpen: NSRect? = nil, screens: [NSRect]? = nil) async throws {
        let asset = AVURLAsset(url: capture.fileURL)
        let duration = try await asset.load(.duration).seconds
        guard duration.isFinite, duration > 0, try await !asset.loadTracks(withMediaType: .video).isEmpty else { throw MovieWriter.Failure.nothingRecorded }
        let hasSound = try await !asset.loadTracks(withMediaType: .audio).isEmpty
        self.capture = capture
        self.host = host
        range = TrimRange(duration: duration)
        playback = MoviePlayback(url: capture.fileURL, range: range)
        strip = TrimStrip(range: range, aspect: capture.pixelSize.height > 0 ? capture.pixelSize.width / capture.pixelSize.height : 1)
        bottomBar = TrimBottomBar(strip: strip)
        bottomBar.muteButton.isHidden = !hasSound
        surface = MovieSurface(player: playback.player)

        let window = NSWindow(contentRect: NSRect(origin: .zero, size: Self.minimumSize),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.title = "Trim"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.toolbar = NSToolbar(identifier: "Trim")
        window.toolbarStyle = .unified
        window.minSize = Self.minimumSize
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        window.collectionBehavior.insert(.fullScreenPrimary)
        super.init(window: window)
        window.delegate = self
        let placement = EditorWindowPlacement(screens: screens ?? EditorWindowPlacement.currentScreens(), stored: nil, newestOpenEditor: newestOpen)
        window.setFrame(placement.frame(chrome: .zero, minimum: Self.minimumSize), display: false)
        // Before the first layout: the strip asks for its pictures then.
        connect()
        buildContent(in: window)
        fitTopBarToTitleBar()
        topBar.show(range)
        window.contentView?.layoutSubtreeIfNeeded()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private func buildContent(in window: NSWindow) {
        guard let content = window.contentView else { return }
        for view in [surface, topBar, bottomBar] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
            view.leadingAnchor.constraint(equalTo: content.leadingAnchor).isActive = true
            view.trailingAnchor.constraint(equalTo: content.trailingAnchor).isActive = true
        }
        let height = topBar.heightAnchor.constraint(equalToConstant: EditorTopBar.defaultHeight)
        topBarHeight = height
        NSLayoutConstraint.activate([
            height, topBar.topAnchor.constraint(equalTo: content.topAnchor),
            surface.topAnchor.constraint(equalTo: topBar.bottomAnchor), surface.bottomAnchor.constraint(equalTo: bottomBar.topAnchor),
            bottomBar.bottomAnchor.constraint(equalTo: content.bottomAnchor), bottomBar.heightAnchor.constraint(equalToConstant: ChromeDrawing.trimBarHeight),
        ])
    }

    private func fitTopBarToTitleBar() {
        guard let window else { return }
        window.layoutIfNeeded()
        topBarHeight?.constant = EditorTopBar.height(fittingTrafficLightsOf: window)
    }

    private func connect() {
        topBar.saveAsButton.onPress = { [weak self] in self?.saveCaptureAs(nil) }
        topBar.doneButton.onPress = { [weak self] in self?.done(nil) }
        topBar.cancelButton.onPress = { [weak self] in self?.work?.cancel() }
        bottomBar.playButton.onPress = { [weak self] in self?.togglePlay() }
        bottomBar.muteButton.onPress = { [weak self] in self?.toggleMute() }
        surface.onClick = { [weak self] in self?.togglePlay() }
        strip.onTrim = { [weak self] in self?.trim($0, to: $1) }
        strip.onScrub = { [weak self] in self?.scrub(to: $0) }
        strip.onPlayPause = { [weak self] in self?.togglePlay() }
        strip.onStep = { [weak self] direction in
            guard let self else { return }
            self.scrub(to: self.strip.playhead + Double(direction) * Self.step)
        }
        strip.onCancel = { [weak self] in self?.cancelOperation(nil) }
        strip.onPictureTimes = { [weak self] in self?.readPictures($0) }
        playback.onTime = { [weak self] in self?.strip.playhead = $0 }
        playback.onPlaying = { [weak self] in self?.bottomBar.show(isPlaying: $0) }
    }

    /// The strip's pictures, as they come.
    private func readPictures(_ moments: [TimeInterval]) {
        reading?.cancel()
        let scale = window?.backingScaleFactor ?? 2
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: capture.fileURL))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 0, height: ChromeDrawing.trimStripHeight * scale)
        // Any picture of its part will do, and a near key frame is quicker.
        let part = CMTime(seconds: range.duration / Double(moments.count) / 2, preferredTimescale: MovieWriter.timescale)
        generator.requestedTimeToleranceBefore = part
        generator.requestedTimeToleranceAfter = part
        let times = moments.map { CMTime(seconds: $0, preferredTimescale: MovieWriter.timescale) }
        reading = Task { [weak self] in
            for await result in generator.images(for: times) {
                guard !Task.isCancelled, let self else { return generator.cancelAllCGImageGeneration() }
                if let picture = try? result.image, let index = times.firstIndex(of: result.requestedTime) { self.strip.setPicture(picture, at: index) }
            }
        }
    }

    // MARK: Choosing

    /// Moves an end, and shows the picture there.
    func trim(_ edge: TrimRange.Edge, to time: TimeInterval) {
        guard !isExporting else { return }
        range.move(edge, to: time)
        strip.range = range
        strip.window?.invalidateCursorRects(for: strip)
        playback.range = range
        topBar.show(range)
        show(range[edge])
    }

    func scrub(to time: TimeInterval) { show(range.clamp(time)) }

    private func show(_ time: TimeInterval) {
        playback.show(time)
        strip.playhead = time
    }

    func togglePlay() {
        guard !isExporting else { return }
        playback.toggle()
        strip.playhead = playback.time
    }

    private func toggleMute() {
        guard !isExporting else { return }
        isMuted.toggle()
        playback.player.isMuted = isMuted
        bottomBar.show(isMuted: isMuted)
    }

    // MARK: Writing

    var isExporting: Bool { work != nil }

    /// What is being written is complete, or given up.
    func finish() async { await work?.value }

    @objc func done(_ sender: Any?) {
        guard !isExporting, !isUploading else { return }
        guard !range.isWhole || isMuted else {
            onDone?(capture)
            return close()
        }
        write { window, movie in
            let duration = try await AVURLAsset(url: movie).load(.duration).seconds
            try Task.checkCancellation()
            _ = try FileManager.default.replaceItemAt(window.capture.fileURL, withItemAt: movie)
            window.capture = window.capture.trimmed(to: duration)
            window.host?.movieDidTrim(window.capture)
            window.onDone?(window.capture)
            window.close()
        }
    }

    /// File › Save As… and its button. The recording stays whole.
    @objc func saveCaptureAs(_ sender: Any?) {
        guard !isExporting, let destination = host?.chooseDestination(for: capture) else { return }
        write { window, movie in
            var copy = window.capture
            copy.fileURL = movie
            try window.host?.put(copy, at: destination)
        }
    }

    /// Writes the kept part beside the recording, and hands it to `then`.
    private func write(then: @escaping @MainActor (TrimWindowController, URL) async throws -> Void) {
        playback.pause()
        show(progress: 0)
        let movie = capture.fileURL.deletingLastPathComponent().appendingPathComponent("\(UUID().uuidString).\(MediaType.video.fileExtension)")
        let export = export, source = capture.fileURL, kept = range.timeRange, isMuted = isMuted
        work = Task {
            defer { try? FileManager.default.removeItem(at: movie) }
            do {
                try await export(source, kept, isMuted, movie) { progress in
                    Task { @MainActor [weak self] in if self?.isExporting == true { self?.show(progress: progress) } }
                }
                try Task.checkCancellation()
                try await then(self, movie)
            } catch {
                if !Task.isCancelled { host?.showError("The trimmed recording could not be written: \(error.localizedDescription)") }
            }
            work = nil
            show(progress: nil)
        }
    }

    private func show(progress: Double?) {
        topBar.show(progress: progress)
        if progress == nil { topBar.show(range) }
        strip.isEnabled = progress == nil
        bottomBar.playButton.isEnabled = progress == nil
        bottomBar.muteButton.isEnabled = progress == nil
    }

    /// The capture was saved from its thumbnail while this window was open.
    func captureWasSaved(_ saved: Capture) { capture = capture.withSavedLocation(of: saved) }

    // MARK: Window

    func show() {
        ScreenPresence.show(self)
        window?.makeFirstResponder(strip)
        guard !isOpen else { return ScreenPresence.activateApp() }
        isOpen = true
        host?.regularWindowDidOpen()
    }

    /// Closes the window whatever it is doing: the capture is gone.
    func discard() {
        work?.cancel()
        close()
    }

    /// Esc stops what is being written; else it closes the window.
    override func cancelOperation(_ sender: Any?) {
        if let work { work.cancel() } else { close() }
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool { !isExporting }

    func windowShouldClose(_ sender: NSWindow) -> Bool { !isExporting }

    func windowDidEnterFullScreen(_ notification: Notification) { fitTopBarToTitleBar() }
    func windowDidExitFullScreen(_ notification: Notification) { fitTopBarToTitleBar() }

    func windowWillClose(_ notification: Notification) {
        guard isOpen else { return }
        isOpen = false
        reading?.cancel()
        playback.end()
        host?.regularWindowDidClose()
        onClose?()
    }
}

/// The recording's picture, as large as fits.
private final class MovieSurface: NSView {
    var onClick: (() -> Void)?
    private let player = AVPlayerLayer()

    init(player: AVPlayer) {
        super.init(frame: .zero)
        self.player.player = player
        self.player.videoGravity = .resizeAspect
        self.player.backgroundColor = NSColor.black.cgColor
        layer = self.player
        wantsLayer = true
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("Recording")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func mouseUp(with event: NSEvent) { onClick?() }
}
