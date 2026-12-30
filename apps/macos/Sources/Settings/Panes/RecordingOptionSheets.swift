import AppKit
import SwiftUI

/// Recording › Highlight clicks › Options…: how a click shows, and a place to
/// try it. A change counts at once.
struct ClickOptionsSheet: View {
    @ObservedObject var settings: AppSettings

    var body: some View {
        OptionsSheet(width: 355, labelEdge: 119) {
            PaneRow(String(localized: .settingsSizeLabel)) {
                PaneSlider(String(localized: .commonSize),
                           value: Binding(get: { Double(settings.clickStyle.stop) }, set: { settings.clickStyle.size = ClickStyle.stops[Int($0.rounded())] }),
                           in: 0...Double(ClickStyle.stops.count - 1), step: 1, width: 162)
            }
            PaneRow(String(localized: .settingsColorLabel)) {
                PanePopUp(selection: $settings.clickStyle.color, title: \.title)
            }
            PaneRow(String(localized: .settingsRecordingClickLookLabel)) {
                PanePopUp(selection: $settings.clickStyle.isFilled,
                          options: [(String(localized: .settingsRecordingClickOutline), false), (String(localized: .settingsRecordingClickFilled), true)])
            }
            PaneRow(String(localized: .settingsRecordingClickAnimationLabel)) {
                Toggle(String(localized: .settingsRecordingClickAnimated), isOn: $settings.clickStyle.isAnimated)
            }
            ZStack {
                Text(String(localized: .settingsRecordingClickPreview))
                ClickPreview(style: settings.clickStyle)
            }
            .frame(width: 321, height: 120)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
            .frame(maxWidth: .infinity)
            .padding(.top, 8)
        }
    }
}

/// Recording › Show keystrokes › Options…: which keys show, and where.
struct KeystrokeOptionsSheet: View {
    @ObservedObject var settings: AppSettings
    /// Kept while it shows.
    @State private var preview: KeystrokesPanel?

    private var size: Binding<Double> {
        let sizes = KeystrokeSize.allCases
        return Binding(get: { Double(sizes.firstIndex(of: settings.keystrokeStyle.size) ?? 0) },
                       set: { settings.keystrokeStyle.size = sizes[min(max(Int($0.rounded()), 0), sizes.count - 1)] })
    }

    var body: some View {
        OptionsSheet(width: 370, labelEdge: 117) {
            PaneRow(String(localized: .settingsSizeLabel)) {
                PaneSlider(String(localized: .commonSize), value: size, in: 0...Double(KeystrokeSize.allCases.count - 1), step: 1, width: 192)
            }
            PaneRow(String(localized: .settingsRecordingPositionLabel)) {
                PanePopUp(selection: $settings.keystrokeStyle.position, title: \.title).accessibilityLabel(String(localized: .settingsRecordingPosition))
            }
            PaneRow(String(localized: .settingsRecordingThemeLabel)) {
                PanePopUp(selection: $settings.keystrokeStyle.theme, title: \.title).accessibilityLabel(String(localized: .settingsRecordingTheme))
                Toggle(String(localized: .settingsRecordingBlurKeys), isOn: $settings.keystrokeStyle.blursBackground)
            }
            PaneRow(String(localized: .settingsRecordingKeysLabel)) {
                Picker(String(localized: .settingsRecordingKeys), selection: $settings.keystrokeStyle.onlyShortcuts) {
                    Text(String(localized: .settingsRecordingAllKeys)).tag(false)
                    Text(String(localized: .settingsRecordingShortcutsOnly)).tag(true)
                }
                .pickerStyle(.radioGroup)
                .labelsHidden()
                PaneNote(String(localized: .settingsRecordingAllKeysNote)).frame(width: 215, alignment: .leading)
            }
        } leading: {
            Button(String(localized: .settingsRecordingPreview)) {
                showPreview()
            }
        }
        .onChange(of: settings.keystrokeStyle) { if preview != nil { showPreview() } }
        .onDisappear { preview?.fadeOut() }
    }

    private func showPreview() {
        preview?.orderOut(nil)
        preview = NSScreen.main.map { KeystrokesPanel.preview(settings.keystrokeStyle, on: $0.frame) }
    }
}

/// Recording › Video › Computer Audio Settings…: whether the Mac's own sound
/// is recorded, and how it goes with the microphone's.
struct AudioOptionsSheet: View {
    @ObservedObject var settings: AppSettings

    var body: some View {
        OptionsSheet(width: 409, labelEdge: 0) {
            VStack(alignment: .leading, spacing: 8) {
                Toggle(String(localized: .settingsRecordingComputerAudio), isOn: $settings.recordComputerAudio)
                note(String(localized: .settingsRecordingComputerAudioNote))
                Text(String(localized: .settingsRecordingTracksLabel)).fontWeight(.medium).padding(.top, 36)
                note(String(localized: .settingsRecordingTracksNote))
                track(false, String(localized: .settingsRecordingTracksSeparate)).padding(.top, 14)
                note(String(localized: .settingsRecordingTracksSeparateNote))
                track(true, String(localized: .settingsRecordingTracksSingle)).padding(.top, 14)
                note(String(localized: .settingsRecordingTracksSingleNote))
            }
            .padding(.horizontal, 40)
            .padding(.vertical, 12)
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    /// One button of the group, with its own explanation under it.
    private func track(_ isOne: Bool, _ title: String) -> some View {
        Picker(String(localized: .settingsRecordingTracks), selection: $settings.recordAudioOnOneTrack) { Text(title).tag(isOne) }
            .pickerStyle(.radioGroup)
            .labelsHidden()
    }
}

/// The options in rows, and OK under them on the right.
private struct OptionsSheet<Content: View, Leading: View>: View {
    let width: CGFloat
    let labelEdge: CGFloat
    @ViewBuilder let content: Content
    /// On the left of OK.
    @ViewBuilder var leading: Leading
    @Environment(\.dismiss) private var dismiss

    init(width: CGFloat, labelEdge: CGFloat, @ViewBuilder content: () -> Content, @ViewBuilder leading: () -> Leading = { EmptyView() }) {
        (self.width, self.labelEdge) = (width, labelEdge)
        self.content = content()
        self.leading = leading()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            content
            HStack {
                leading
                Spacer()
                Button { dismiss() } label: { Text(String(localized: .commonOk)).frame(width: 58) }.keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 16)
            .padding(.top, -4)
        }
        .environment(\.paneLabelEdge, labelEdge)
        .padding(.top, 28)
        .padding(.bottom, 17)
        .frame(width: width)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// Shows a click where it is clicked, as a recording does.
struct ClickPreview: NSViewRepresentable {
    let style: ClickStyle

    func makeNSView(context: Context) -> Surface { Surface() }
    func updateNSView(_ view: Surface, context: Context) { view.style = style }

    final class Surface: NSView {
        var style = ClickStyle()

        init() {
            super.init(frame: .zero)
            wantsLayer = true
            layer?.masksToBounds = true
            setAccessibilityElement(true)
            setAccessibilityRole(.button)
            setAccessibilityLabel(String(localized: .settingsRecordingClickPreview))
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) { click(at: convert(event.locationInWindow, from: nil)) }

        override func accessibilityPerformPress() -> Bool {
            click(at: CGPoint(x: bounds.midX, y: bounds.midY))
            return true
        }

        func click(at point: CGPoint) {
            guard let layer else { return }
            ClickRingsPanel.show(style, at: point, in: layer, scale: window?.backingScaleFactor ?? 2)
        }
    }
}
