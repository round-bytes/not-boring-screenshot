import AVFoundation
import SwiftUI

/// Settings › Recording, in three parts.
struct RecordingPane: View {
    enum Segment: String, CaseIterable {
        case general, video, gif

        var title: String {
            switch self {
            case .general: "General"
            case .video: "Video"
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
            Picker("Recording settings", selection: $segment) {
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
        PaneRow("Controls:") {
            Toggle("Show controls while recording", isOn: $settings.showRecordingControls)
        }
        PaneRow("Menu bar:") {
            Toggle("Display recording time", isOn: $settings.showRecordingTimeInMenuBar)
        }
        PaneRow("Retina:") {
            Toggle("Scale Retina videos to 1x", isOn: $settings.scaleRetinaVideosTo1x)
        }
        PaneGap()
        PaneRow("Cursor:") {
            Toggle("Show cursor", isOn: $settings.showCursorInRecordings)
            HStack {
                Toggle("Highlight clicks", isOn: $settings.highlightClicks)
                Button("Options…") { sheet = .clicks }.accessibilityLabel("Click options")
            }
        }
        PaneRow("Keyboard:") {
            HStack {
                Toggle("Show keystrokes", isOn: Binding(get: { settings.showKeystrokes }, set: { switches.set(.inputMonitoring, $0) }))
                Button("Options…") { sheet = .keystrokes }.accessibilityLabel("Keystroke options")
            }
            RefusalNote(part: .inputMonitoring, switches: switches)
        }
        PaneGap()
        PaneRow("Recording area:") {
            Toggle("Remember last selection", isOn: $settings.rememberRecordingSelection)
            Toggle("Dim screen while recording", isOn: $settings.dimScreenWhileRecording)
            Toggle("Show countdown", isOn: $settings.showRecordingCountdown)
        }
    }

    @ViewBuilder
    private var gif: some View {
        let range = AppSettings.gifFPSRange
        PaneRow("GIF FPS:") {
            HStack(alignment: .top, spacing: 8) {
                PaneSlider("GIF FPS", value: Binding(get: { Double(settings.gifFPS) }, set: { settings.gifFPS = Int($0.rounded()) }),
                           in: Double(range.lowerBound)...Double(range.upperBound), captions: ["\(range.lowerBound)", "\(range.upperBound)"])
                PaneNumberField("GIF FPS", value: $settings.gifFPS, in: range)
            }
        }
        PaneRow("GIF quality:") {
            PaneSlider("GIF quality", value: $settings.gifQuality, in: 0...1, captions: ["Low", "High"])
        }
        PaneRow("File size:") {
            Toggle("Optimize GIFs", isOn: $settings.optimizeGIFs)
            PaneNote("Stores only what changes from one picture to the next.")
        }
        PaneRow("GIF size:") {
            PanePopUp(selection: $settings.gifSize, title: \.title)
            PaneNote("A smaller recording keeps its own size.")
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
        PaneRow("Max resolution:") {
            PanePopUp(selection: $settings.maxVideoResolution, title: \.title)
        }
        PaneRow("Video FPS:") {
            PanePopUp(selection: $settings.videoFPS, title: \.title)
        }
        PaneGap()
        PaneRow("Audio:") {
            Toggle("Record computer audio", isOn: $settings.recordComputerAudio)
        }
        PaneRow("Microphone:") {
            PanePopUp(selection: Binding(get: { switches.microphone(among: devices) }, set: { switches.use($0) }),
                      options: MicrophoneChoice.options(devices))
                .accessibilityLabel("Microphone")
            RefusalNote(part: .microphone, switches: switches)
            Toggle("Record audio in mono", isOn: $settings.recordAudioInMono)
        }
        PaneGap()
        PaneRow("After recording:") {
            Toggle("Open Video Editor", isOn: $settings.openVideoEditorAfterRecording)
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
                Button("Open Settings") { part.openSettings() }
                    .buttonStyle(.link)
                    .accessibilityLabel("Open the \(part.settingsName) Settings")
            }
        }
    }
}
