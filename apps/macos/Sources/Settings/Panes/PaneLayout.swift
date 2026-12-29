import SwiftUI

/// Every settings pane is this wide; the window's height follows the pane.
let settingsPaneWidth: CGFloat = 600
/// Popups and sliders in a pane share one width, so they line up.
let paneControlWidth: CGFloat = 220

/// The label column is this wide in every pane, so labels and controls line
/// up from one tab to the next.
let paneLabelWidth: CGFloat = 180

/// The space round a pane's content.
let panePadding: CGFloat = 20

/// A sentence centred in a pane wraps at the width of the pane less its
/// label column, so its lines are no longer than a row's.
let paneSentenceWidth: CGFloat = settingsPaneWidth - 2 * panePadding - paneLabelWidth

/// Between a line's small glyph and its words, as a failure's warning sign.
let paneGlyphGap: CGFloat = 4

/// The colour of the glyph that marks a failure in a pane.
let paneFailureTint = Color(nsColor: Notice.Outcome.failure.tint)

/// A settings pane in the classic preferences layout: a right-aligned label
/// column ending in colons, the controls beside it, `panePadding` round it,
/// content from the top.
struct Pane<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            content
        }
        .padding(panePadding)
        .frame(width: settingsPaneWidth, alignment: .topLeading)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// One row of a pane: `PaneRow("Startup:") { Toggle(…) }`. The label sits
/// in the right-aligned label column, on the baseline of the first control;
/// the content is left-aligned beside it and may stack several controls.
struct PaneRow<Content: View>: View {
    let label: String
    @ViewBuilder let content: Content

    init(_ label: String, @ViewBuilder content: () -> Content) {
        self.label = label
        self.content = content()
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label)
                .frame(width: paneLabelWidth, alignment: .trailing)
                .accessibilityHidden(label.isEmpty)
            VStack(alignment: .leading, spacing: 6) {
                content
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// A line of explanation under a control, in the secondary style.
struct PaneNote: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Something that failed, under the control that tried: a red warning glyph
/// before the sentence, in the primary style, so it does not read as a hint
/// (`PaneNote`). VoiceOver reads the sentence as an error.
struct PaneFailure: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: paneGlyphGap) {
            Image(nsImage: Icon.image(.failure, "", for: .paneNote) ?? NSImage())
                .renderingMode(.template)
                .foregroundStyle(paneFailureTint)
                .accessibilityHidden(true)
            Text(text)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(String(localized: .settingsErrorLabel(message: text)))
    }
}

/// A gap between groups of rows.
struct PaneGap: View {
    var body: some View {
        Color.clear.frame(height: 8)
    }
}

extension View {
    /// A popup or slider at the pane's shared control width.
    func paneControl() -> some View {
        labelsHidden().frame(width: paneControlWidth)
    }
}
