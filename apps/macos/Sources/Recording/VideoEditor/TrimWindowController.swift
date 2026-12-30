import AppKit
import AVFoundation
import SwiftUI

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
/// keep, how it is written, and Save As and Done at the foot. Done puts the kept part in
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
        didSet { bottomBar.show(waitsForUpload: isUploading) }
    }
    var isMuted: Bool { styleModel.isMuted }
    /// What is shown and written from: the take without the pointer when the
    /// recording has one, or else the recording.
    private let source: URL
    private let take: URL?
    /// The clicks seen while recording, for zoom and click rings.
    let clicks: ClickTrack
    let styleModel: VideoStyleModel
    private let estimate: SizeEstimate
    private var stylePopover: NSPopover?
    private var zoomPopover: NSPopover?
    private var previewing: Task<Void, Never>?
    var style: VideoStyle { styleModel.style }
    let playback: MoviePlayback
    let strip: TrimStrip
    let lane: ZoomLane
    let topBar = TrimTopBar()
    let bottomBar: TrimBottomBar
    private let surface: MovieSurface
    private weak var host: TrimHost?
    private var topBarHeight: NSLayoutConstraint?
    private var bottomBarHeight: NSLayoutConstraint?
    private var work: Task<Void, Never>?
    private var reading: Task<Void, Never>?
    private var isOpen = false

    /// Why Done, the card's Trim and its Upload wait: Done puts the trimmed
    /// movie in the recording's place, while an upload reads that file part
    /// by part.
    static let waitsForUpload = String(localized: .trimWaitsForUpload)
    static let uploadWaitsForTrim = String(localized: .trimUploadWaits)

    /// How far an arrow key goes: a picture, at 30 a second.
    static let step: TimeInterval = 1 / 30
    private static let minimumSize = NSSize(width: 640, height: 560)

    /// Throws when the file is no movie. `newestOpen` is the frame of the
    /// Trim window opened last, which this one is put beside.
    init(capture: Capture, host: TrimHost?, newestOpen: NSRect? = nil, screens: [NSRect]? = nil) async throws {
        let asset = AVURLAsset(url: capture.fileURL)
        let duration = try await asset.load(.duration).seconds
        guard duration.isFinite, duration > 0, let pictures = try await asset.loadTracks(withMediaType: .video).first else { throw MovieWriter.Failure.nothingRecorded }
        let hasSound = try await !asset.loadTracks(withMediaType: .audio).isEmpty
        self.capture = capture
        self.host = host
        clicks = ClickTrack.read(beside: capture.fileURL)
        take = PointerTake.exists(beside: capture.fileURL) ? PointerTake.url(beside: capture.fileURL) : nil
        source = take ?? capture.fileURL
        let recorded = try await pictures.load(.naturalSize)
        estimate = try await SizeEstimate.read(asset, duration: duration)
        styleModel = VideoStyleModel(hasClicks: !clicks.clicks.isEmpty, hasTake: take != nil, hasSound: hasSound, source: recorded, duration: duration, track: clicks)
        range = TrimRange(duration: duration)
        playback = MoviePlayback(url: source, range: range)
        strip = TrimStrip(range: range, aspect: capture.pixelSize.height > 0 ? capture.pixelSize.width / capture.pixelSize.height : 1)
        lane = ZoomLane(duration: duration)
        bottomBar = TrimBottomBar(strip: strip, lane: lane, model: styleModel)
        surface = MovieSurface(player: playback.player)

        let window = NSWindow(contentRect: NSRect(origin: .zero, size: Self.minimumSize),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.title = String(localized: .cardTrim)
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
        showEstimate()
        window.contentView?.layoutSubtreeIfNeeded()
        if !style.isPlain { preview(style) }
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
        let lower = bottomBar.heightAnchor.constraint(equalToConstant: bottomBar.height)
        bottomBarHeight = lower
        NSLayoutConstraint.activate([
            height, topBar.topAnchor.constraint(equalTo: content.topAnchor),
            surface.topAnchor.constraint(equalTo: topBar.bottomAnchor), surface.bottomAnchor.constraint(equalTo: bottomBar.topAnchor),
            bottomBar.bottomAnchor.constraint(equalTo: content.bottomAnchor), lower,
        ])
    }

    private func fitTopBarToTitleBar() {
        guard let window else { return }
        window.layoutIfNeeded()
        topBarHeight?.constant = EditorTopBar.height(fittingTrafficLightsOf: window)
    }

    private func connect() {
        bottomBar.saveAsButton.onPress = { [weak self] in self?.saveCaptureAs(nil) }
        bottomBar.doneButton.onPress = { [weak self] in self?.done(nil) }
        bottomBar.cancelButton.onPress = { [weak self] in self?.cancelOperation(nil) }
        bottomBar.playButton.onPress = { [weak self] in self?.togglePlay() }
        bottomBar.styleButton.onPress = { [weak self] in self?.showStyle() }
        styleModel.onChange = { [weak self] in
            self?.preview($0)
            self?.showZooms()
            self?.showEstimate()
        }
        styleModel.onOutput = { [weak self] in
            guard let self else { return }
            self.playback.setVolume($0.volume)
            self.playback.player.isMuted = self.isMuted
            self.showEstimate()
        }
        surface.onClick = { [weak self] in self?.togglePlay() }
        strip.onTrim = { [weak self] in self?.trim($0, to: $1) }
        strip.onScrub = { [weak self] in self?.scrub(to: $0) }
        strip.onPlayPause = { [weak self] in self?.togglePlay() }
        strip.onStep = { [weak self] direction in
            guard let self else { return }
            self.scrub(to: self.strip.playhead + Double(direction) * Self.step)
        }
        strip.onCancel = { [weak self] in self?.cancelOperation(nil) }
        styleModel.onAddZoom = { [weak self] in
            guard let self else { return }
            self.stylePopover?.close()
            self.addZoom(at: self.strip.playhead)
        }
        lane.onAdd = { [weak self] in self?.addZoom(at: $0) }
        lane.onMove = { [weak self] in self?.styleModel.moveZoom($0, to: $1) }
        lane.onTrim = { [weak self] in self?.styleModel.trimZoom($0, $1, to: $2) }
        lane.onRemove = { [weak self] in self?.removeZoom($0) }
        lane.onOpen = { [weak self] in self?.openZoom($0) }
        lane.onOtherKey = { [weak self] in self?.strip.keyDown(with: $0) }
        strip.onPictureTimes = { [weak self] in self?.readPictures($0) }
        playback.onTime = { [weak self] in self?.strip.playhead = $0 }
        playback.onPlaying = { [weak self] in self?.bottomBar.show(isPlaying: $0) }
    }

    /// The strip's pictures, as they come.
    private func readPictures(_ moments: [TimeInterval]) {
        reading?.cancel()
        let scale = window?.backingScaleFactor ?? 2
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: source))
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
        showEstimate()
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

    /// About how large the file will be, beside Cancel.
    private func showEstimate() {
        let scale = styleModel.source.width > 0 ? styleModel.size.width / styleModel.source.width : 1
        let text = SizeEstimate.text(estimate.bytes(seconds: range.length, scale: scale, options: styleModel.output, isMuted: isMuted))
        bottomBar.show(estimate: text)
    }

    // MARK: Style

    private func showStyle() {
        guard !isExporting else { return }
        if let stylePopover, stylePopover.isShown { return stylePopover.close() }
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = NSHostingController(rootView: VideoStyleView(model: styleModel))
        stylePopover = popover
        let button = bottomBar.styleButton
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .maxY)
    }

    /// The lane is there while something is zoomed.
    private func showZooms() {
        let zooms = styleModel.zooms
        lane.parts = zooms
        if let selected = lane.selected, !zooms.contains(where: { $0.id == selected }) { lane.selected = nil }
        guard lane.isHidden != zooms.isEmpty else { return }
        lane.isHidden = zooms.isEmpty
        bottomBarHeight?.constant = bottomBar.height
        bottomBar.needsLayout = true
        window?.layoutIfNeeded()
    }

    /// Adds a part at `time` and opens it; a beep where there is no room.
    func addZoom(at time: TimeInterval) {
        guard !isExporting else { return }
        guard let id = styleModel.addZoom(at: time) else { return NSSound.beep() }
        openZoom(id)
    }

    func removeZoom(_ id: Int) {
        zoomPopover?.close()
        styleModel.removeZoom(id)
        window?.makeFirstResponder(lane.isHidden ? strip : lane)
    }

    /// The part's own amount and place, over it, with the recording standing
    /// in its middle to show them.
    private func openZoom(_ id: Int) {
        guard !isExporting, let part = styleModel.zooms.first(where: { $0.id == id }) else { return }
        lane.selected = id
        let middle = range.clamp((part.start + part.end) / 2)
        playback.pause()
        show(middle)
        readZoomPicture(at: middle)
        zoomPopover?.close()
        guard window?.isVisible == true else { return }
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = NSHostingController(rootView: ZoomPartView(model: styleModel, id: id) { [weak self] in self?.removeZoom(id) })
        zoomPopover = popover
        popover.show(relativeTo: lane.frame(of: part).intersection(lane.bounds), of: lane, preferredEdge: .maxY)
    }

    private func readZoomPicture(at time: TimeInterval) {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: source))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 560, height: 400)
        Task { [weak self] in
            let picture = try? await generator.image(at: CMTime(seconds: time, preferredTimescale: MovieWriter.timescale)).image
            if let picture { self?.styleModel.zoomPicture = picture }
        }
    }

    /// The player shows the recording as it would be written.
    private func preview(_ style: VideoStyle) {
        previewing?.cancel()
        guard let item = playback.player.currentItem else { return }
        let clicks = clicks
        previewing = Task { [weak self] in
            let composition = style.isPlain ? nil : try? await StyledExporter.composition(for: item.asset, style: style, track: clicks)
            guard !Task.isCancelled, let self else { return }
            item.videoComposition = composition
            // A still picture is only drawn again when asked for.
            if !self.playback.isPlaying { self.playback.show(self.playback.time) }
        }
    }

    // MARK: Writing

    var isExporting: Bool { work != nil }

    /// What is being written is complete, or given up.
    func finish() async { await work?.value }

    @objc func done(_ sender: Any?) {
        guard !isExporting, !isUploading else { return }
        let output = styleModel.output
        guard !range.isWhole || isMuted || style != styleModel.initial || output != ExportOptions() else {
            onDone?(capture)
            return close()
        }
        let kept = range, style = style
        write { window, movie in
            let asset = AVURLAsset(url: movie)
            let duration = try await asset.load(.duration).seconds
            let size = try await asset.loadTracks(withMediaType: .video).first?.load(.naturalSize)
            try Task.checkCancellation()
            _ = try FileManager.default.replaceItemAt(window.capture.fileURL, withItemAt: movie)
            window.capture = window.capture.trimmed(to: duration)
            if let size, size != window.capture.pixelSize, !style.isPlain || output.changesPictures {
                window.capture = window.capture.rewritten(pixelSize: size)
            }
            await window.keepWhatCanBeChanged(kept, style: style, output: output)
            window.host?.movieDidTrim(window.capture)
            window.onDone?(window.capture)
            window.close()
        }
    }

    /// After Done: the clicks and the take are cut with the movie, or thrown
    /// away once what they are for has been drawn in for good.
    private func keepWhatCanBeChanged(_ kept: TrimRange, style: VideoStyle, output: ExportOptions) async {
        guard style.keepsTheTake, output == ExportOptions() else {
            ClickTrack().write(beside: capture.fileURL)
            if let take { try? FileManager.default.removeItem(at: take) }
            return
        }
        clicks.cut(from: kept.start, to: kept.end).write(beside: capture.fileURL)
        guard let take else { return }
        let cut = take.deletingLastPathComponent().appendingPathComponent("\(UUID().uuidString).\(MediaType.video.fileExtension)")
        do {
            try await MovieExporter.export(take, range: kept.timeRange, muteAudio: isMuted, to: cut)
            _ = try FileManager.default.replaceItemAt(take, withItemAt: cut)
        } catch {
            // A take that no longer matches the movie is worse than none.
            try? FileManager.default.removeItem(at: cut)
            try? FileManager.default.removeItem(at: take)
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
        var export = export
        let output = styleModel.output
        if !style.isPlain || output != ExportOptions() {
            let style = style, clicks = clicks
            export = { try await StyledExporter.export($0, range: $1, muteAudio: $2, style: style, track: clicks, to: $3, options: output, progress: $4) }
        }
        let source = source, kept = range.timeRange, isMuted = isMuted
        work = Task {
            defer { try? FileManager.default.removeItem(at: movie) }
            do {
                try await export(source, kept, isMuted, movie) { progress in
                    Task { @MainActor [weak self] in if self?.isExporting == true { self?.show(progress: progress) } }
                }
                try Task.checkCancellation()
                try await then(self, movie)
            } catch {
                if !Task.isCancelled { host?.showError(String(localized: .errorTrimNotWritten(error: error.localizedDescription))) }
            }
            work = nil
            show(progress: nil)
        }
    }

    private func show(progress: Double?) {
        bottomBar.show(progress: progress)
        styleModel.isWriting = progress != nil
        if progress != nil {
            stylePopover?.close()
            zoomPopover?.close()
        }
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
        previewing?.cancel()
        stylePopover?.close()
        zoomPopover?.close()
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
        setAccessibilityLabel(String(localized: .cardRecording))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func mouseUp(with event: NSEvent) { onClick?() }
}
