import AppKit
import SwiftUI

/// Recording › Highlight clicks › Options…: how the ring looks. A change
/// counts at once.
struct ClickOptionsSheet: View {
    @ObservedObject var settings: AppSettings

    var body: some View {
        OptionsSheet(title: String(localized: .settingsRecordingHighlightClicks), isStandard: settings.clickStyle == ClickStyle(), reset: { settings.clickStyle = ClickStyle() }) {
            RingPreview(style: settings.clickStyle)
                .frame(maxWidth: .infinity)
                .frame(height: 120)
                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color(nsColor: .separatorColor)))
                .accessibilityHidden(true)
            OptionRow(String(localized: .settingsColorLabel)) {
                // A well has no text to line up with the label.
                HexColorWell(hex: $settings.clickStyle.colorHex, fallback: ClickStyle().colorHex)
                    .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
            }
            OptionRow(String(localized: .settingsSizeLabel)) {
                PaneSlider(String(localized: .commonSize), value: Binding(get: { Double(settings.clickStyle.size) }, set: { settings.clickStyle.size = CGFloat($0.rounded()) }),
                           in: ClickStyle.sizes, captions: [String(localized: .commonSmall), String(localized: .commonLarge)])
            }
            OptionRow(String(localized: .settingsRecordingClickLookLabel)) {
                VStack(alignment: .leading, spacing: 6) {
                    Toggle(String(localized: .settingsRecordingClickFilled), isOn: $settings.clickStyle.isFilled)
                    Toggle(String(localized: .settingsRecordingClickAnimated), isOn: $settings.clickStyle.isAnimated)
                }
            }
        }
        .onDisappear {
            if NSColorPanel.sharedColorPanelExists { NSColorPanel.shared.close() }
        }
    }
}

/// Recording › Show keystrokes › Options…: which keys show, and where.
struct KeystrokeOptionsSheet: View {
    @ObservedObject var settings: AppSettings

    var body: some View {
        OptionsSheet(title: String(localized: .settingsRecordingShowKeystrokes), isStandard: settings.keystrokeStyle == KeystrokeStyle(),
                     reset: { settings.keystrokeStyle = KeystrokeStyle() }) {
            KeystrokesPreview(style: settings.keystrokeStyle)
                .frame(width: KeystrokesPreview.size.width, height: KeystrokesPreview.size.height)
                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color(nsColor: .separatorColor)))
                .accessibilityElement()
                .accessibilityLabel(String(localized: .settingsRecordingKeysPreview))
            OptionRow(String(localized: .settingsRecordingKeysLabel)) {
                VStack(alignment: .leading, spacing: 6) {
                    Picker(String(localized: .settingsRecordingKeys), selection: $settings.keystrokeStyle.onlyShortcuts) {
                        Text(String(localized: .settingsRecordingShortcutsOnly)).tag(true)
                        Text(String(localized: .settingsRecordingAllKeys)).tag(false)
                    }
                    .pickerStyle(.radioGroup)
                    .labelsHidden()
                    PaneNote(String(localized: .settingsRecordingAllKeysNote))
                }
            }
            OptionRow(String(localized: .settingsRecordingPositionLabel)) {
                PanePopUp(selection: $settings.keystrokeStyle.position, title: \.title).accessibilityLabel(String(localized: .settingsRecordingPosition))
            }
            OptionRow(String(localized: .settingsSizeLabel)) {
                PanePopUp(selection: $settings.keystrokeStyle.size, title: \.title).accessibilityLabel(String(localized: .commonSize))
            }
            OptionRow(String(localized: .settingsRecordingThemeLabel)) {
                PanePopUp(selection: $settings.keystrokeStyle.theme, title: \.title).accessibilityLabel(String(localized: .settingsRecordingTheme))
            }
            Toggle(String(localized: .settingsRecordingBlurKeys), isOn: $settings.keystrokeStyle.blursBackground)
                .padding(.leading, 72)
        }
    }
}

/// A title, the options, Reset and Done.
private struct OptionsSheet<Content: View>: View {
    let title: String
    let isStandard: Bool
    let reset: () -> Void
    @ViewBuilder let content: Content
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.headline)
            content
            HStack {
                Button(String(localized: .commonReset), action: reset).disabled(isStandard)
                Spacer()
                Button(String(localized: .commonDone)) { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(panePadding)
        .frame(width: 340)
    }
}

/// One option of a sheet, its name in a column of its own as in a pane.
private struct OptionRow<Content: View>: View {
    let label: String
    @ViewBuilder let content: Content

    init(_ label: String, @ViewBuilder content: () -> Content) {
        self.label = label
        self.content = content()
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label).frame(width: 64, alignment: .trailing)
            content
        }
    }
}

/// The ring as it is drawn in a recording, at its widest, round a pointer.
private struct RingPreview: NSViewRepresentable {
    let style: ClickStyle

    func makeNSView(context: Context) -> RingView { RingView() }
    func updateNSView(_ view: RingView, context: Context) { view.style = style }

    final class RingView: NSView {
        var style = ClickStyle() { didSet { needsLayout = true } }
        private var ring: CALayer?
        private let pointer = NSImageView(image: NSCursor.arrow.image)

        init() {
            super.init(frame: .zero)
            wantsLayer = true
            addSubview(pointer)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        override func layout() {
            super.layout()
            ring?.removeFromSuperlayer()
            let ring = ClickRingsPanel.ring(style, scale: window?.backingScaleFactor ?? 2)
            ring.position = CGPoint(x: bounds.midX, y: bounds.midY)
            layer?.insertSublayer(ring, at: 0)
            self.ring = ring
            // The tip of the pointer is where the click is.
            let size = NSCursor.arrow.image.size, tip = NSCursor.arrow.hotSpot
            pointer.frame = CGRect(x: bounds.midX - tip.x, y: bounds.midY - size.height + tip.y, width: size.width, height: size.height)
        }
    }
}

/// The keys as a recording shows them, where they would be.
private struct KeystrokesPreview: NSViewRepresentable {
    static let size = CGSize(width: 300, height: 130)

    let style: KeystrokeStyle

    func makeNSView(context: Context) -> NSView { NSView(frame: CGRect(origin: .zero, size: Self.size)) }

    func updateNSView(_ view: NSView, context: Context) {
        view.subviews.forEach { $0.removeFromSuperview() }
        view.addSubview(KeystrokesPanel.preview(style, size: Self.size))
    }
}
