import SwiftUI

/// What the Trim window's settings hold: those under the strip, and those of
/// the Style popover.
@MainActor
final class VideoStyleModel: ObservableObject {
    @Published var style: VideoStyle { didSet { if style != oldValue { onChange?(style) } } }
    @Published var output = ExportOptions() { didSet { if output != oldValue { onOutput?(output) } } }
    /// What is done to the sound: one thing at a time.
    enum Sound: CaseIterable {
        case unchanged, mono, mute, volume

        var title: String {
            switch self {
            case .unchanged: String(localized: .videoAudioUnchanged)
            case .mono: String(localized: .videoAudioMono)
            case .mute: String(localized: .videoAudioMute)
            case .volume: String(localized: .videoAudioVolume)
            }
        }
    }

    @Published var sound = Sound.unchanged { didSet { if sound != oldValue { soundChanged() } } }
    /// Where the volume's slider stands; it counts while `sound` is `.volume`.
    @Published private(set) var volume = 1.0
    var isMuted: Bool { sound == .mute }
    /// While the movie is written nothing can be chosen.
    @Published var isWriting = false
    /// The recording's size in pixels, and how long it is.
    let source: CGSize
    let duration: TimeInterval
    /// Where the pointer was, and its clicks.
    let track: ClickTrack
    /// The recording where the part that is open begins.
    @Published var zoomPicture: CGImage?
    /// Adds a part where the recording stands.
    var onAddZoom: (() -> Void)?
    /// The style the recording already is in.
    let initial: VideoStyle
    /// Zoom and click rings need clicks that were seen while recording.
    let hasClicks: Bool
    /// The recording was made without the pointer, so it can be changed.
    let hasTake: Bool
    let hasSound: Bool
    var onChange: ((VideoStyle) -> Void)?
    var onOutput: ((ExportOptions) -> Void)?

    init(hasClicks: Bool, hasTake: Bool = false, hasSound: Bool = true, source: CGSize = CGSize(width: 1920, height: 1080), duration: TimeInterval = 0,
         track: ClickTrack = ClickTrack()) {
        self.source = source
        self.duration = duration
        self.track = track
        self.hasClicks = hasClicks
        self.hasTake = hasTake
        self.hasSound = hasSound
        initial = hasTake ? .pointerOnly : VideoStyle()
        style = initial
    }

    // MARK: Zoom

    var zooms: [ZoomPart] { style.zooms(for: track, duration: duration) }

    /// Whether a part can go where the pointer goes.
    var knowsPointer: Bool { !track.pointer.isEmpty || hasClicks }

    var zoomsOnClicks: Bool {
        get { style.zoomsOnClicks }
        set {
            let parts = zooms.fromClicks(newValue, track.clicks, duration: duration)
            style.zoomsOnClicks = newValue
            // What clicks alone make needs no list.
            style.zooms = parts.contains { !$0.isFromClicks } ? parts : nil
        }
    }

    /// Adds a part at `time`; nil where there is no room.
    func addZoom(at time: TimeInterval) -> Int? {
        guard let (parts, id) = zooms.adding(at: time, spot: knowsPointer ? nil : CGPoint(x: 0.5, y: 0.5), duration: duration) else { return nil }
        style.zooms = parts
        return id
    }

    func changeZoom(_ id: Int, _ change: (inout ZoomPart) -> Void) { style.zooms = zooms.changing(id, change) }
    func moveZoom(_ id: Int, to start: TimeInterval) { style.zooms = zooms.moving(id, to: start, duration: duration) }
    func trimZoom(_ id: Int, _ edge: TrimRange.Edge, to time: TimeInterval) { style.zooms = zooms.moving(edge, of: id, to: time, duration: duration) }
    func removeZoom(_ id: Int) { style.zooms = zooms.filter { $0.id != id } }

    /// What is in the middle of the part's middle picture.
    func focus(of part: ZoomPart) -> CGPoint {
        ZoomPlan(parts: [part], track: track, follows: style.followsPointer).state(at: (part.start + part.end) / 2).focus
    }

    // MARK: Output

    /// The pictures before `output` makes them smaller.
    var canvas: CGSize { style.isPlain ? source : style.canvas(for: source) }
    var size: CGSize { output.size(for: canvas) }

    /// One side as typed; the other follows, and the recording's own size is
    /// the most there is.
    func setWidth(_ width: Int) { output.fit = CGFloat(width) >= canvas.width ? .original : .width(width) }
    func setHeight(_ height: Int) { output.fit = CGFloat(height) >= canvas.height ? .original : .height(height) }

    /// Neither the recording's own size nor one of the list.
    var isCustomFit: Bool {
        switch output.fit {
        case .original: false
        case .width: true
        case .height(let height): !offeredHeights.contains(height)
        }
    }

    /// The heights of the list that make the pictures smaller.
    var offeredHeights: [Int] { ExportOptions.heights.filter { CGFloat($0) < canvas.height } }

    /// The recorded volume is easy to come back to.
    func setVolume(_ volume: Double) {
        self.volume = abs(volume - 1) < 0.04 ? 1 : volume
        if sound == .volume { soundChanged() } else { sound = .volume }
    }

    private func soundChanged() {
        var output = output
        output.isMono = sound == .mono
        output.volume = sound == .volume ? volume : 1
        // Muting changes no option, and is told all the same.
        if output == self.output { onOutput?(output) } else { self.output = output }
    }

    var isUnchanged: Bool { style == initial && output == ExportOptions() && !isMuted }

    func resetStyle() { style = initial }
}

struct VideoStyleView: View {
    @ObservedObject var model: VideoStyleModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            look
            Divider()
            movement
            if model.hasTake {
                Divider()
                pointer
            }
            Divider()
            Button(String(localized: .commonReset)) { model.resetStyle() }.disabled(model.style == model.initial)
        }
        .padding(16)
        .frame(width: 280)
    }

    @ViewBuilder
    private var look: some View {
        Picker(String(localized: .videoBackdrop), selection: $model.style.backdrop) {
            ForEach(VideoStyle.Backdrop.allCases, id: \.self) { Text($0.title).tag($0) }
        }
        Picker(String(localized: .videoShape), selection: $model.style.shape) {
            ForEach(VideoStyle.Shape.allCases, id: \.self) { Text($0.title).tag($0) }
        }
        Group {
            Slider(value: $model.style.padding, in: VideoStyle.paddings) { Text(String(localized: .videoPadding)) }
            Toggle(String(localized: .videoRoundedCorners), isOn: $model.style.roundsCorners)
            Toggle(String(localized: .commonShadow), isOn: $model.style.castsShadow)
        }
        .disabled(model.style.backdrop == .none)
    }

    @ViewBuilder
    private var movement: some View {
        Group {
            Toggle(String(localized: .videoZoomOnClicks), isOn: $model.zoomsOnClicks)
            Toggle(String(localized: .videoFollowPointer), isOn: $model.style.followsPointer).disabled(!model.style.zoomsOnClicks)
        }
        .disabled(!model.hasClicks)
        Group {
            Slider(value: $model.style.zoom, in: VideoStyle.zooms) { Text(String(localized: .videoZoom)) }
            Slider(value: $model.style.motionBlur, in: 0...1) { Text(String(localized: .videoMotionBlur)) }
        }
        .disabled(model.zooms.isEmpty)
        Button(String(localized: .zoomAdd)) { model.onAddZoom?() }.help(String(localized: .zoomAddHint))
        Group {
            Toggle(String(localized: .videoShowClicks), isOn: $model.style.showsClicks)
        }
        .disabled(!model.hasClicks)
        if !model.hasClicks {
            Text(String(localized: .videoNoClicks)).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private var pointer: some View {
        Toggle(String(localized: .videoShowPointer), isOn: $model.style.drawsPointer)
        Group {
            Slider(value: $model.style.pointerSize, in: VideoStyle.pointerSizes) { Text(String(localized: .videoPointerSize)) }
            Slider(value: $model.style.pointerSmoothing, in: 0...1) { Text(String(localized: .videoPointerSmoothing)) }
        }
        .disabled(!model.style.drawsPointer)
    }
}
