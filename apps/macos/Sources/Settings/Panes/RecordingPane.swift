import AVFoundation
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
        case clicks, keystrokes
        var id: String { rawValue }
    }

    @ObservedObject var settings: AppSettings
    let microphones: MicrophoneProviding
    @StateObject private var switches: RecordingSwitches
    @State private var segment: Segment
    @State private var sheet: Sheet?

    init(settings: AppSettings, switches: @autoclosure @escaping () -> RecordingSwitches, microphones: MicrophoneProviding, segment: Segment = .general) {
        self.settings = settings
        self.microphones = microphones
        _switches = StateObject(wrappedValue: switches())
        _segment = State(initialValue: segment)
    }

    var body: some View {
        Pane {
            Picker(String(localized: .settingsRecordingPicker), selection: $segment) {
                ForEach(Segment.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .frame(maxWidth: .infinity)
            PaneGap()
            switch segment {
            case .general: general
            case .video: VideoRows(settings: settings, switches: switches, microphones: microphones)
            case .gif: gif
            }
        }
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .clicks: ClickOptionsSheet(settings: settings)
            case .keystrokes: KeystrokeOptionsSheet(settings: settings)
            }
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
            PaneNote(String(localized: .settingsRecordingHideNotificationsNote))
        }
        PaneGap()
        PaneRow(String(localized: .settingsCursor)) {
            Toggle(String(localized: .settingsRecordingShowCursor), isOn: $settings.showCursorInRecordings)
            Toggle(String(localized: .settingsRecordingEditPointer), isOn: $settings.editPointerLater)
                .disabled(!settings.showCursorInRecordings)
            PaneNote(String(localized: .settingsRecordingEditPointerNote))
            HStack {
                Toggle(String(localized: .settingsRecordingHighlightClicks), isOn: $settings.highlightClicks)
                Button(String(localized: .commonOptions)) { sheet = .clicks }.accessibilityLabel(String(localized: .settingsRecordingClickOptions))
            }
        }
        PaneRow(String(localized: .settingsRecordingKeyboard)) {
            HStack {
                Toggle(String(localized: .settingsRecordingShowKeystrokes), isOn: Binding(get: { settings.showKeystrokes }, set: { switches.set(.inputMonitoring, $0) }))
                Button(String(localized: .commonOptions)) { sheet = .keystrokes }.accessibilityLabel(String(localized: .settingsRecordingKeystrokeOptions))
            }
            RefusalNote(part: .inputMonitoring, switches: switches)
        }
        PaneGap()
        PaneRow(String(localized: .settingsRecordingArea)) {
            Toggle(String(localized: .settingsRememberLastSelection), isOn: $settings.rememberRecordingSelection)
            Toggle(String(localized: .settingsRecordingDimScreen), isOn: $settings.dimScreenWhileRecording)
            Toggle(String(localized: .settingsRecordingShowCountdown), isOn: $settings.showRecordingCountdown)
        }
    }

    @ViewBuilder
    private var gif: some View {
        let range = AppSettings.gifFPSRange
        PaneRow(String(localized: .settingsRecordingGifFpsLabel)) {
            HStack(alignment: .top, spacing: 8) {
                PaneSlider(String(localized: .settingsRecordingGifFps), value: Binding(get: { Double(settings.gifFPS) }, set: { settings.gifFPS = Int($0.rounded()) }),
                           in: Double(range.lowerBound)...Double(range.upperBound), captions: ["\(range.lowerBound)", "\(range.upperBound)"])
                PaneNumberField(String(localized: .settingsRecordingGifFps), value: $settings.gifFPS, in: range)
            }
        }
        PaneRow(String(localized: .settingsRecordingGifQualityLabel)) {
            PaneSlider(String(localized: .settingsRecordingGifQuality), value: $settings.gifQuality, in: 0...1, captions: [String(localized: .commonLow), String(localized: .commonHigh)])
        }
        PaneRow(String(localized: .settingsRecordingFileSize)) {
            Toggle(String(localized: .settingsRecordingOptimizeGifs), isOn: $settings.optimizeGIFs)
            PaneNote(String(localized: .settingsRecordingOptimizeGifsNote))
        }
        PaneRow(String(localized: .settingsRecordingGifSize)) {
            PanePopUp(selection: $settings.gifSize, title: \.title)
            PaneNote(String(localized: .settingsRecordingGifSizeNote))
        }
    }
}

/// The Video part. It looks for microphones only when it is shown.
private struct VideoRows: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var switches: RecordingSwitches
    let microphones: MicrophoneProviding
    @State private var devices: [InputDevice] = []

    var body: some View {
        PaneRow(String(localized: .settingsRecordingMaxResolution)) {
            PanePopUp(selection: $settings.maxVideoResolution, title: \.title)
        }
        PaneRow(String(localized: .settingsRecordingVideoFps)) {
            PanePopUp(selection: $settings.videoFPS, title: \.title)
        }
        PaneGap()
        PaneRow(String(localized: .settingsRecordingAudio)) {
            Toggle(String(localized: .settingsRecordingComputerAudio), isOn: $settings.recordComputerAudio)
        }
        PaneRow(String(localized: .settingsRecordingMicrophoneLabel)) {
            PanePopUp(selection: Binding(get: { switches.microphone(among: devices) }, set: { switches.use($0) }),
                      options: MicrophoneChoice.options(devices))
                .accessibilityLabel(String(localized: .settingsRecordingMicrophone))
            RefusalNote(part: .microphone, switches: switches)
            Toggle(String(localized: .settingsRecordingMono), isOn: $settings.recordAudioInMono)
            Picker(String(localized: .settingsRecordingTracks), selection: $settings.recordAudioOnOneTrack) {
                Text(String(localized: .settingsRecordingTracksSeparate)).tag(false)
                Text(String(localized: .settingsRecordingTracksSingle)).tag(true)
            }
            .pickerStyle(.radioGroup)
            .labelsHidden()
            PaneNote(String(localized: .settingsRecordingTracksNote))
        }
        PaneGap()
        PaneRow(String(localized: .settingsRecordingAfterRecording)) {
            Toggle(String(localized: .settingsRecordingOpenVideoEditor), isOn: $settings.openVideoEditorAfterRecording)
        }
        .onAppear { devices = microphones.devices() }
        .onReceive(NotificationCenter.default.publisher(for: AVCaptureDevice.wasConnectedNotification)) { _ in devices = microphones.devices() }
        .onReceive(NotificationCenter.default.publisher(for: AVCaptureDevice.wasDisconnectedNotification)) { _ in devices = microphones.devices() }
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
