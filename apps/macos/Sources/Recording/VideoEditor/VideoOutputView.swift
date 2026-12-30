import SwiftUI

/// Under the strip of the Trim window: how good and how large the pictures
/// are written on the left, what is done to the sound on the right.
struct VideoOutputView: View {
    @ObservedObject var model: VideoStyleModel

    static let height: CGFloat = 176
    private static let labelWidth: CGFloat = 92
    private static let fieldWidth: CGFloat = 64
    private static let volumeWidth: CGFloat = 190

    var body: some View {
        HStack(spacing: 10) {
            group { pictures }
            group { sound.disabled(!model.hasSound) }
        }
        .padding(.horizontal, EditorTopBar.edgeInset)
        .frame(height: Self.height)
        .disabled(model.isWriting)
    }

    private func group(_ content: () -> some View) -> some View {
        content()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
    }

    // MARK: Pictures

    private var pictures: some View {
        VStack(alignment: .leading, spacing: 11) {
            row(String(localized: .videoQualityLabel)) {
                Slider(value: quality, in: 0...Double(ExportOptions.Quality.allCases.count - 1), step: 1) { Text(String(localized: .videoQualityLabel)) }
                    .labelsHidden()
                    .accessibilityValue(model.output.quality.title)
                Text(model.output.quality.title).font(.subheadline).foregroundStyle(.secondary).frame(width: 66, alignment: .leading)
            }
            row(String(localized: .videoDimensions)) {
                Picker(String(localized: .videoDimensions), selection: $model.output.fit) {
                    Text(title(.original, String(localized: .videoShapeOriginal))).tag(ExportOptions.Fit.original)
                    ForEach(model.offeredHeights, id: \.self) { Text(title(.height($0), "\($0)p")).tag(ExportOptions.Fit.height($0)) }
                    if model.isCustomFit { Text(title(model.output.fit, String(localized: .videoSizeCustom))).tag(model.output.fit) }
                }
                .labelsHidden()
            }
            row(String(localized: .videoWidthLabel)) { side(String(localized: .editorWidth), \.width, set: model.setWidth) }
            row(String(localized: .videoHeightLabel)) { side(String(localized: .editorHeight), \.height, set: model.setHeight) }
        }
        .padding(.horizontal, 14)
    }

    private func row(_ label: String, @ViewBuilder _ content: () -> some View) -> some View {
        HStack(spacing: 8) {
            Text(label).frame(width: Self.labelWidth, alignment: .trailing).accessibilityHidden(true)
            content()
        }
    }

    private var quality: Binding<Double> {
        let all = ExportOptions.Quality.allCases
        return Binding(get: { Double(all.firstIndex(of: model.output.quality) ?? all.count - 1) },
                       set: { model.output.quality = all[min(max(Int($0.rounded()), 0), all.count - 1)] })
    }

    /// "1280 x 720  (720p)": the size as it would be written, and its name.
    private func title(_ fit: ExportOptions.Fit, _ name: String) -> String {
        var options = model.output
        options.fit = fit
        let size = options.size(for: model.canvas)
        return String(localized: .videoSizeNamed(width: String(Int(size.width)), height: String(Int(size.height)), name: name))
    }

    private func side(_ name: String, _ side: KeyPath<CGSize, CGFloat>, set: @escaping (Int) -> Void) -> some View {
        let most = max(Int(model.canvas[keyPath: side]), 1)
        return PaneNumberField(name, value: Binding(get: { Int(model.size[keyPath: side]) }, set: set), in: min(ExportOptions.shortest, most)...most,
                               isLive: true, width: Self.fieldWidth)
    }

    // MARK: Sound

    private var sound: some View {
        HStack(alignment: .top, spacing: 12) {
            Text(String(localized: .videoAudio)).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                Picker(String(localized: .videoAudio), selection: $model.sound) {
                    ForEach(VideoStyleModel.Sound.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.radioGroup)
                .labelsHidden()
                PaneSlider(String(localized: .videoVolume), value: Binding(get: { model.volume }, set: model.setVolume), in: ExportOptions.volumes,
                           captions: [0, 1, 2].map { Double($0).formatted(.percent) }, width: Self.volumeWidth)
                    .padding(.leading, 18)
                    .disabled(model.sound != .volume)
            }
        }
    }
}
