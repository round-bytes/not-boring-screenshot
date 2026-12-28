import AppKit

/// A bar of the Trim window. Its empty parts move the window.
@MainActor
class TrimBar: NSView {
    fileprivate let background = Glass.barBackground()

    init() {
        super.init(frame: .zero)
        addSubview(background)
        setAccessibilityElement(true)
        setAccessibilityRole(.toolbar)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layout() {
        super.layout()
        background.frame = bounds
    }

    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        if event.clickCount == 2 {
            EditorTopBar.titleBarDoubleClick(window)
        } else {
            window.performDrag(with: event)
        }
    }

    /// `pill` with its right edge at `right`; where the next one ends.
    fileprivate func place(_ pill: Pill, right: CGFloat) -> CGFloat {
        let height = ChromeDrawing.pillHeight, width = pill.naturalWidth
        pill.frame = NSRect(x: right - width, y: ((bounds.height - height) / 2).rounded(), width: width, height: height)
        return right - width - ChromeDrawing.capturePanelSpacing
    }
}

/// In the title bar: how long it will be, Save As and Done; while the movie
/// is written, how far that is, and Cancel.
@MainActor
final class TrimTopBar: TrimBar {
    let saveAsButton = PillButton(name: String(localized: .commonSaveAs), parts: [.text(String(localized: .commonSaveAs))])
    let doneButton = PillButton(name: String(localized: .commonDone), parts: [.text(String(localized: .commonDone))], accent: true)
    let cancelButton = PillButton(name: String(localized: .commonCancel), parts: [.text(String(localized: .commonCancel))])
    private let time = PassThroughLabel(labelWithString: "")
    private static let doneTip = String(localized: .editorDoneHint)

    override init() {
        super.init()
        setAccessibilityLabel(String(localized: .cardTrim))
        time.font = Typography.recordingTime
        time.textColor = .secondaryLabelColor
        doneButton.body.keyEquivalent = "\r"
        doneButton.body.keyEquivalentModifierMask = [.command]
        doneButton.body.toolTip = Self.doneTip
        [time, saveAsButton, doneButton, cancelButton].forEach(addSubview)
        show(progress: nil)
    }

    var timeText: String { time.stringValue }

    /// The length of what is kept, and of all when that is more.
    func show(_ range: TrimRange) {
        let kept = RecordingTime.exact(range.length)
        write(range.isWhole ? kept : String(localized: .trimLengthOf(kept: kept, total: RecordingTime.exact(range.duration))))
    }

    /// nil when nothing is being written.
    func show(progress: Double?) {
        if let progress { write(String(localized: .trimProgress(percent: String(Int(progress * 100))))) }
        saveAsButton.isHidden = progress != nil
        doneButton.isHidden = progress != nil
        cancelButton.isHidden = progress == nil
    }

    /// Done is dimmed while the recording uploads, and its tooltip says why.
    func show(waitsForUpload: Bool) {
        doneButton.isEnabled = !waitsForUpload
        doneButton.body.toolTip = waitsForUpload ? TrimWindowController.waitsForUpload : Self.doneTip
    }

    private func write(_ text: String) {
        time.stringValue = text
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let right = bounds.width - EditorTopBar.edgeInset
        _ = place(saveAsButton, right: place(doneButton, right: right))
        _ = place(cancelButton, right: right)
        let size = time.fittingSize
        time.frame = NSRect(x: ((bounds.width - size.width) / 2).rounded(), y: ((bounds.height - size.height) / 2).rounded(), width: size.width, height: size.height)
    }
}

/// Play, the strip, and Mute for a recording with sound.
@MainActor
final class TrimBottomBar: TrimBar {
    let playButton = PillButton(name: String(localized: .trimPlay), parts: [], square: true)
    let muteButton = PillButton(name: String(localized: .trimMute), parts: [], square: true)
    let styleButton = PillButton(name: String(localized: .videoStyle), parts: [.text(String(localized: .videoStyle))])
    let strip: TrimStrip

    init(strip: TrimStrip) {
        self.strip = strip
        super.init()
        setAccessibilityLabel(String(localized: .trimPlayback))
        [playButton, strip, muteButton, styleButton].forEach(addSubview)
        show(isPlaying: false)
        show(isMuted: false)
    }

    func show(isPlaying: Bool) { face(playButton, isPlaying ? .pause : .play, isPlaying ? String(localized: .recordingPause) : String(localized: .trimPlay)) }

    func show(isMuted: Bool) {
        face(muteButton, isMuted ? .computerAudioOff : .computerAudio, isMuted ? String(localized: .trimUnmute) : String(localized: .trimMute))
    }

    private func face(_ button: PillButton, _ role: Icon.Role, _ name: String) {
        button.body.parts = Icon.image(role, name).map { [.image($0)] } ?? [.text(name)]
        button.body.toolTip = name
        button.body.setAccessibilityLabel(name)
    }

    override func layout() {
        super.layout()
        let inset = EditorTopBar.edgeInset, height = ChromeDrawing.trimStripHeight
        _ = place(playButton, right: inset + playButton.naturalWidth)
        var right = place(styleButton, right: bounds.width - inset)
        if !muteButton.isHidden { right = place(muteButton, right: right) }
        let left = playButton.frame.maxX + ChromeDrawing.capturePanelSpacing
        strip.frame = NSRect(x: left, y: ((bounds.height - height) / 2).rounded(), width: max(right - left, 0), height: height)
    }
}
