import AppKit
import AVFoundation

/// A large look at a card's capture, beside the card, for as long as the
/// pointer rests on that card: a recording plays once and stays on its last
/// picture, a GIF runs, a screenshot is just shown.
@MainActor
final class CardPreview {
    /// The capture shown now.
    private(set) var captureID: UUID?
    private(set) var panel: NSPanel?
    private(set) var player: AVPlayer?

    func show(_ capture: Capture, at frame: CGRect) {
        show(capture.id, file: capture.fileURL, media: capture.media, at: frame)
    }

    func show(_ id: UUID, file: URL, media: MediaType, at frame: CGRect) {
        close()
        let content: NSView
        if media == .video {
            let player = AVPlayer(url: file)
            player.actionAtItemEnd = .pause
            self.player = player
            content = PreviewMovieView(player: player)
        } else {
            let picture = NSImageView()
            picture.image = NSImage(contentsOf: file)
            picture.imageScaling = .scaleProportionallyUpOrDown
            picture.animates = true
            content = picture
        }
        let panel = Self.makePanel(content, frame: frame)
        self.panel = panel
        captureID = id
        ScreenPresence.orderFront(panel)
        if ScreenPresence.isEnabled { player?.play() }
    }

    func close() {
        player?.pause()
        player?.replaceCurrentItem(with: nil)
        player = nil
        panel?.orderOut(nil)
        panel = nil
        captureID = nil
    }

    private static func makePanel(_ content: NSView, frame: CGRect) -> NSPanel {
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.animationBehavior = .none
        // Only to look at: a click goes to what is beneath.
        panel.ignoresMouseEvents = true
        let box = NSView(frame: CGRect(origin: .zero, size: frame.size))
        box.wantsLayer = true
        box.layer?.cornerRadius = CornerRadius.floating(for: frame.size)
        box.layer?.cornerCurve = .continuous
        box.layer?.masksToBounds = true
        content.frame = box.bounds
        content.autoresizingMask = [.width, .height]
        box.addSubview(content)
        panel.contentView = box
        return panel
    }
}

/// A recording's picture, filling the preview.
private final class PreviewMovieView: NSView {
    init(player: AVPlayer) {
        super.init(frame: .zero)
        let picture = AVPlayerLayer(player: player)
        picture.videoGravity = .resizeAspect
        layer = picture
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
}
