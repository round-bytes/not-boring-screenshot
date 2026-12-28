import SwiftUI

/// What the Trim window's Style popover holds.
@MainActor
final class VideoStyleModel: ObservableObject {
    @Published var style: VideoStyle { didSet { if style != oldValue { onChange?(style) } } }
    @Published var output = ExportOptions() { didSet { onVolume?(output.volume) } }
    /// The style the recording already is in.
    let initial: VideoStyle
    /// Zoom and click rings need clicks that were seen while recording.
    let hasClicks: Bool
    /// The recording was made without the pointer, so it can be changed.
    let hasTake: Bool
    let hasSound: Bool
    var onChange: ((VideoStyle) -> Void)?
    var onVolume: ((Double) -> Void)?

    init(hasClicks: Bool, hasTake: Bool = false, hasSound: Bool = true) {
        self.hasClicks = hasClicks
        self.hasTake = hasTake
        self.hasSound = hasSound
        initial = hasTake ? .pointerOnly : VideoStyle()
        style = initial
    }

    var isUnchanged: Bool { style == initial && output == ExportOptions() }

    func reset() {
        style = initial
        output = ExportOptions()
    }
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
            output
            Button(String(localized: .commonReset)) { model.reset() }.disabled(model.isUnchanged)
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
            Toggle(String(localized: .videoZoomOnClicks), isOn: $model.style.zoomsOnClicks)
            Group {
                Toggle(String(localized: .videoFollowPointer), isOn: $model.style.followsPointer)
                Slider(value: $model.style.zoom, in: VideoStyle.zooms) { Text(String(localized: .videoZoom)) }
                Slider(value: $model.style.motionBlur, in: 0...1) { Text(String(localized: .videoMotionBlur)) }
            }
            .disabled(!model.style.zoomsOnClicks)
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

    @ViewBuilder
    private var output: some View {
        Picker(String(localized: .videoQuality), selection: $model.output.quality) {
            ForEach(ExportOptions.Quality.allCases, id: \.self) { Text($0.title).tag($0) }
        }
        Picker(String(localized: .videoSize), selection: $model.output.maxHeight) {
            Text(String(localized: .videoShapeOriginal)).tag(Int?.none)
            ForEach(ExportOptions.heights, id: \.self) { Text(verbatim: "\($0)p").tag(Int?.some($0)) }
        }
        Group {
            Slider(value: $model.output.volume, in: 0...1) { Text(String(localized: .videoVolume)) }
            Toggle(String(localized: .videoMono), isOn: $model.output.isMono)
        }
        .disabled(!model.hasSound)
    }
}
