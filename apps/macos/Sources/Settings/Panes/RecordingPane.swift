import SwiftUI

/// Settings › Recording, in three parts.
struct RecordingPane: View {
    enum Segment: String, CaseIterable {
        case general, video, gif

        var title: String {
            switch self {
            case .general: String(localized: .settingsRecordingGeneral)
            case .video: String(localized: .settingsRecordingVideo)
            case .gif: "GIF"
            }
        }
    }

    private enum Sheet: String, Identifiable {
        case clicks, keystrokes, audio
        var id: String { rawValue }
    }

    @ObservedObject var settings: AppSettings
    @StateObject private var switches: RecordingSwitches
    @State private var segment: Segment
    @State private var sheet: Sheet?

    init(settings: AppSettings, switches: @autoclosure @escaping () -> RecordingSwitches, segment: Segment = .general) {
        self.settings = settings
        _switches = StateObject(wrappedValue: switches())
        _segment = State(initialValue: segment)
    }

    /// The box round a part, whose name buttons stand on its upper edge.
    private static let box = (inset: panePadding, top: CGFloat(12), height: CGFloat(355), corner: CGFloat(5))

    var body: some View {
        ZStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 14) {
                switch segment {
                case .general: general
                case .video: video
                case .gif: gif
                }
            }
            .environment(\.paneLabelEdge, labelEdge)
            .padding(.top, 34)
            .padding(.bottom, panePadding)
            .frame(maxWidth: .infinity, minHeight: Self.box.height, alignment: .topLeading)
            .background {
                RoundedRectangle(cornerRadius: Self.box.corner).fill(Color.primary.opacity(0.03))
                    .overlay(RoundedRectangle(cornerRadius: Self.box.corner).strokeBorder(Color(nsColor: .separatorColor)))
                    .padding(.horizontal, Self.box.inset)
            }
            .padding(.top, Self.box.top)
            Picker(String(localized: .settingsRecordingPicker), selection: $segment) {
                ForEach(Segment.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .background(Color(nsColor: .windowBackgroundColor), in: Capsule())
        }
        .padding(.top, 10)
        .padding(.bottom, panePadding)
        .frame(width: settingsPaneWidth, alignment: .topLeading)
        .fixedSize(horizontal: false, vertical: true)
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .clicks: ClickOptionsSheet(settings: settings)
            case .keystrokes: KeystrokeOptionsSheet(settings: settings)
            case .audio: AudioOptionsSheet(settings: settings)
            }
        }
    }

    private var labelEdge: CGFloat {
        switch segment {
        case .general: 242
        case .video: 244
        case .gif: 227
        }
    }

    @ViewBuilder
    private var general: some View {
        PaneRow(String(localized: .settingsRecordingControls)) {
            Toggle(String(localized: .settingsRecordingShowControls), isOn: $settings.showRecordingControls)
        }
        PaneRow(String(localized: .settingsMenuBar)) {
            Toggle(String(localized: .settingsRecordingShowTime), isOn: $settings.showRecordingTimeInMenuBar)
        }
        PaneRow(String(localized: .settingsRetina)) {
            Toggle(String(localized: .settingsRecordingScaleRetina), isOn: $settings.scaleRetinaVideosTo1x)
        }
        PaneRow(String(localized: .settingsRecordingNotificationsLabel)) {
            Toggle(String(localized: .settingsRecordingHideNotifications), isOn: $settings.hideNotificationsInRecordings)
                .help(String(localized: .settingsRecordingHideNotificationsNote))
            // What it takes to silence them is said once it matters.
            if settings.hideNotificationsInRecordings { PaneNote(String(localized: .settingsRecordingHideNotificationsNote)) }
        }
        PaneRow(String(localized: .settingsCursor)) {
            Toggle(String(localized: .settingsRecordingShowCursor), isOn: $settings.showCursorInRecordings)
            options(String(localized: .settingsRecordingClickOptions), .clicks, isOn: settings.highlightClicks) {
                Toggle(String(localized: .settingsRecordingHighlightClicks), isOn: $settings.highlightClicks)
            }
            Toggle(String(localized: .settingsRecordingEditPointer), isOn: $settings.editPointerLater)
                .disabled(!settings.showCursorInRecordings)
                .help(String(localized: .settingsRecordingEditPointerNote))
        }
        PaneRow(String(localized: .settingsRecordingKeyboard)) {
            options(String(localized: .settingsRecordingKeystrokeOptions), .keystrokes, isOn: settings.showKeystrokes) {
                Toggle(String(localized: .settingsRecordingShowKeystrokes),
                       isOn: Binding(get: { settings.showKeystrokes }, set: { switches.set(.inputMonitoring, $0) }))
            }
            RefusalNote(part: .inputMonitoring, switches: switches)
        }
        PaneRow(String(localized: .settingsRecordingArea)) {
            Toggle(String(localized: .settingsRememberLastSelection), isOn: $settings.rememberRecordingSelection)
            Toggle(String(localized: .settingsRecordingDimScreen), isOn: $settings.dimScreenWhileRecording)
            Toggle(String(localized: .settingsRecordingShowCountdown), isOn: $settings.showRecordingCountdown)
        }
    }

    /// A switch with Options… beside it, for while it is on.
    private func options(_ name: String, _ sheet: Sheet, isOn: Bool, @ViewBuilder toggle: () -> some View) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            toggle()
            Button(String(localized: .commonOptions)) { self.sheet = sheet }
                .controlSize(.small)
                .disabled(!isOn)
                .accessibilityLabel(name)
        }
        .frame(height: 20)
    }

    @ViewBuilder
    private var video: some View {
        PaneRow(String(localized: .settingsRecordingMaxResolution)) {
            PanePopUp(selection: $settings.maxVideoResolution, title: \.title)
            PaneNote(String(localized: .settingsRecordingMaxResolutionNote))
        }
        .padding(.top, 7)
        PaneRow(String(localized: .settingsRecordingVideoFps)) {
            PanePopUp(selection: $settings.videoFPS, title: \.title)
        }
        .padding(.top, 4)
        PaneRow(String(localized: .settingsRecordingAudio)) {
            Button(String(localized: .settingsRecordingAudioSettings)) { sheet = .audio }
            Toggle(String(localized: .settingsRecordingMono), isOn: $settings.recordAudioInMono)
        }
        .padding(.top, 4)
        PaneRow(String(localized: .settingsRecordingAfterRecording)) {
            Toggle(String(localized: .settingsRecordingOpenVideoEditor), isOn: $settings.openVideoEditorAfterRecording)
            PaneNote(String(localized: .settingsRecordingOpenVideoEditorNote))
        }
        .padding(.top, 8)
    }

    @ViewBuilder
    private var gif: some View {
        let range = AppSettings.gifFPSRange
        PaneRow(String(localized: .settingsRecordingGifFpsLabel)) {
            HStack(spacing: 6) {
                PaneNumberField(String(localized: .settingsRecordingGifFps), value: $settings.gifFPS, in: range)
                PaneSlider(String(localized: .settingsRecordingGifFps), value: Binding(get: { Double(settings.gifFPS) }, set: { settings.gifFPS = Int($0.rounded()) }),
                           in: Double(range.lowerBound)...Double(range.upperBound), width: 200)
            }
        }
        .padding(.top, 5)
        PaneRow(String(localized: .settingsRecordingGifQualityLabel)) {
            HStack(alignment: .top, spacing: 12) {
                PaneSlider(String(localized: .settingsRecordingGifQuality), value: $settings.gifQuality, in: 0...1, step: 0.1,
                           captions: [String(localized: .commonLow), String(localized: .commonHigh)], width: 163)
                Toggle(String(localized: .settingsRecordingOptimizeGifs), isOn: $settings.optimizeGIFs)
                    .controlSize(.small)
                    .help(String(localized: .settingsRecordingOptimizeGifsNote))
            }
            PaneNote(String(localized: .settingsRecordingGifQualityNote))
        }
        .padding(.top, 8)
        PaneRow(String(localized: .settingsRecordingGifSize)) {
            PanePopUp(selection: $settings.gifSize, title: \.title)
            PaneNote(String(localized: .settingsRecordingGifSizeNote))
        }
        .padding(.top, 14)
    }
}

/// Under a switch that would not go on: why, and the way to change it.
private struct RefusalNote: View {
    let part: RecordingPermission
    @ObservedObject var switches: RecordingSwitches

    var body: some View {
        if let refused = switches.refused, refused.part == part {
            PaneNote(part.explanation(refused.refusal))
            // While macOS is asking, its own window has the button.
            if refused.refusal != .asking {
                Button(String(localized: .settingsRecordingOpenSystemSettings)) { part.openSettings() }
                    .buttonStyle(.link)
                    .accessibilityLabel(String(localized: .settingsRecordingOpenNamedSettings(name: part.settingsName)))
            }
        }
    }
}
