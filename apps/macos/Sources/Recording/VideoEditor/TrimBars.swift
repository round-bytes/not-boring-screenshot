import AppKit
import SwiftUI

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

    /// `pill` with its right edge at `right` and `middle` at half its height;
    /// where the next one ends.
    fileprivate func place(_ pill: Pill, right: CGFloat, middle: CGFloat) -> CGFloat {
        let height = ChromeDrawing.pillHeight, width = pill.naturalWidth
        pill.frame = NSRect(x: right - width, y: (middle - height / 2).rounded(), width: width, height: height)
        return right - width - ChromeDrawing.capturePanelSpacing
    }
}

/// In the title bar: how long what is kept is.
@MainActor
final class TrimTopBar: TrimBar {
    private let time = PassThroughLabel(labelWithString: "")

    override init() {
        super.init()
        setAccessibilityLabel(String(localized: .cardTrim))
        time.font = Typography.recordingTime
        time.textColor = .secondaryLabelColor
        addSubview(time)
    }

    var timeText: String { time.stringValue }

    /// The length of what is kept, and of all when that is more.
    func show(_ range: TrimRange) {
        let kept = RecordingTime.exact(range.length)
        time.stringValue = range.isWhole ? kept : String(localized: .trimLengthOf(kept: kept, total: RecordingTime.exact(range.duration)))
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let size = time.fittingSize
        time.frame = NSRect(x: ((bounds.width - size.width) / 2).rounded(), y: ((bounds.height - size.height) / 2).rounded(), width: size.width, height: size.height)
    }
}

/// Under the movie, from the top: Play and the strip, with the zoomed parts
/// below it; the settings of what is written; and a row with Cancel, about
/// how large the file will be, Style, Save As and Done.
@MainActor
final class TrimBottomBar: TrimBar {
    let playButton = PillButton(name: String(localized: .trimPlay), parts: [], square: true)
    let cancelButton = PillButton(name: String(localized: .commonCancel), parts: [.text(String(localized: .commonCancel))])
    let styleButton = PillButton(name: String(localized: .videoStyle), parts: [.text(String(localized: .videoStyle))])
    let saveAsButton = PillButton(name: String(localized: .commonSaveAs), parts: [.text(String(localized: .commonSaveAs))])
    let doneButton = PillButton(name: String(localized: .commonDone), parts: [.text(String(localized: .commonDone))], accent: true)
    let strip: TrimStrip
    let lane: ZoomLane
    private let settings: NSView
    private let status = PassThroughLabel(labelWithString: "")
    private var estimate = ""
    private static let doneTip = String(localized: .editorDoneHint)

    init(strip: TrimStrip, lane: ZoomLane, model: VideoStyleModel) {
        self.strip = strip
        self.lane = lane
        let settings = NSHostingView(rootView: VideoOutputView(model: model))
        settings.safeAreaRegions = []
        settings.sizingOptions = []
        self.settings = settings
        lane.isHidden = true
        super.init()
        setAccessibilityLabel(String(localized: .trimPlayback))
        status.font = Typography.recordingTime
        status.textColor = .secondaryLabelColor
        status.lineBreakMode = .byTruncatingTail
        doneButton.body.keyEquivalent = "\r"
        doneButton.body.keyEquivalentModifierMask = [.command]
        doneButton.body.toolTip = Self.doneTip
        [playButton, strip, lane, settings, cancelButton, status, styleButton, saveAsButton, doneButton].forEach(addSubview)
        show(isPlaying: false)
    }

    /// How high the bar is; more while there are zoomed parts.
    var height: CGFloat { ChromeDrawing.trimBarHeight + laneRoom + VideoOutputView.height + ChromeDrawing.trimFooterHeight }
    private var laneRoom: CGFloat { lane.isHidden ? 0 : ChromeDrawing.zoomLaneHeight + ChromeDrawing.zoomLaneGap }

    var statusText: String { status.stringValue }

    func show(isPlaying: Bool) {
        let name = isPlaying ? String(localized: .recordingPause) : String(localized: .trimPlay)
        playButton.body.parts = Icon.image(isPlaying ? .pause : .play, name).map { [.image($0)] } ?? [.text(name)]
        playButton.body.toolTip = name
        playButton.body.setAccessibilityLabel(name)
    }

    /// About how large the file will be.
    func show(estimate: String) {
        self.estimate = String(localized: .videoEstimatedSize(size: estimate))
        if !doneButton.isHidden { write(self.estimate) }
    }

    /// How much of the movie is written; nil when nothing is. Cancel stays
    /// either way: it stops the writing, or closes the window.
    func show(progress: Double?) {
        write(progress.map { String(localized: .trimProgress(percent: String(Int($0 * 100)))) } ?? estimate)
        [styleButton, saveAsButton, doneButton].forEach { $0.isHidden = progress != nil }
        playButton.isEnabled = progress == nil
        strip.isEnabled = progress == nil
        lane.isEnabled = progress == nil
    }

    /// Done is dimmed while the recording uploads, and its tooltip says why.
    func show(waitsForUpload: Bool) {
        doneButton.isEnabled = !waitsForUpload
        doneButton.body.toolTip = waitsForUpload ? TrimWindowController.waitsForUpload : Self.doneTip
    }

    private func write(_ text: String) {
        status.stringValue = text
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let inset = EditorTopBar.edgeInset, gap = ChromeDrawing.capturePanelSpacing, footer = ChromeDrawing.trimFooterHeight
        settings.frame = NSRect(x: 0, y: footer, width: bounds.width, height: VideoOutputView.height)

        // The row at the foot.
        var right = bounds.width - inset
        for button in [doneButton, saveAsButton, styleButton] { right = place(button, right: right, middle: footer / 2) }
        _ = place(cancelButton, right: inset + cancelButton.naturalWidth, middle: footer / 2)
        let text = status.fittingSize, left = cancelButton.frame.maxX + 2 * gap
        status.frame = NSRect(x: left, y: ((footer - text.height) / 2).rounded(), width: max(min(text.width, right - left), 0), height: text.height)

        // The strip, over the zoomed parts.
        let middle = settings.frame.maxY + laneRoom + ChromeDrawing.trimBarHeight / 2, height = ChromeDrawing.trimStripHeight
        _ = place(playButton, right: inset + playButton.naturalWidth, middle: middle)
        let start = playButton.frame.maxX + gap
        strip.frame = NSRect(x: start, y: (middle - height / 2).rounded(), width: max(bounds.width - inset - start, 0), height: height)
        lane.frame = NSRect(x: start, y: strip.frame.minY - ChromeDrawing.zoomLaneGap - ChromeDrawing.zoomLaneHeight, width: strip.frame.width, height: ChromeDrawing.zoomLaneHeight)
    }
}
