import SwiftUI

/// Every settings pane is this wide; the window's height follows the pane.
let settingsPaneWidth: CGFloat = 670
/// A popup, field or slider whose width is not its own.
let paneControlWidth: CGFloat = 220

/// The space round a pane's content.
let panePadding: CGFloat = 20
/// Between a pane's rows, from a label to its controls, and from one control
/// of a row to the next under it.
let paneRowSpacing: CGFloat = 17
let paneLabelGap: CGFloat = 19
let paneControlSpacing: CGFloat = 10

/// A line of explanation wraps at this width, and a sentence centred in a
/// pane at the wider one.
let paneNoteWidth: CGFloat = 272
let paneSentenceWidth: CGFloat = 380

/// Between a line's small glyph and its words, as a failure's warning sign.
let paneGlyphGap: CGFloat = 4

/// The colour of the glyph that marks a failure in a pane.
let paneFailureTint = Color(nsColor: Notice.Outcome.failure.tint)

/// Where the labels of a pane end. Each tab has its own, so that its rows
/// stand in the middle of the window.
private struct PaneLabelEdgeKey: EnvironmentKey {
    static let defaultValue: CGFloat = 242
}

extension EnvironmentValues {
    var paneLabelEdge: CGFloat {
        get { self[PaneLabelEdgeKey.self] }
        set { self[PaneLabelEdgeKey.self] = newValue }
    }
}

/// A settings pane in the classic preferences layout: right-aligned labels
/// ending in colons at `labelEdge`, the controls beside them, lines between
/// the groups, content from the top.
struct Pane<Content: View>: View {
    var labelEdge = PaneLabelEdgeKey.defaultValue
    var spacing = paneRowSpacing
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: spacing) {
            content
        }
        .environment(\.paneLabelEdge, labelEdge)
        .padding(.vertical, panePadding)
        .frame(width: settingsPaneWidth, alignment: .topLeading)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// One row of a pane: `PaneRow("Startup:") { Toggle(…) }`. The label ends at
/// the pane's label edge, on the baseline of the first control; the content
/// is left-aligned beside it and may stack several controls.
struct PaneRow<Content: View>: View {
    let label: String
    @ViewBuilder let content: Content
    @Environment(\.paneLabelEdge) private var labelEdge

    init(_ label: String, @ViewBuilder content: () -> Content) {
        self.label = label
        self.content = content()
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: paneLabelGap) {
            Text(label)
                .fixedSize()
                .frame(width: labelEdge, alignment: .trailing)
                .accessibilityHidden(label.isEmpty)
            VStack(alignment: .leading, spacing: paneControlSpacing) {
                content
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.trailing, panePadding)
    }
}

/// A smaller choice that belongs to the control above it: its name, small
/// and grey, before it.
struct PaneSubrow<Content: View>: View {
    let label: String
    /// The names of rows under one another take the same width.
    var labelWidth: CGFloat?
    @ViewBuilder let content: Content

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label).font(.subheadline).foregroundStyle(.secondary).frame(width: labelWidth, alignment: .leading)
            content
        }
        .controlSize(.small)
    }
}

/// A line of explanation under a control, small and grey.
struct PaneNote: View {
    let text: String
    let width: CGFloat

    init(_ text: String, width: CGFloat = paneNoteWidth) {
        self.text = text
        self.width = width
    }

    var body: some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: width, alignment: .leading)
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

/// The line between two groups of rows, from edge to edge of the window.
struct PaneLine: View {
    /// Over and under it, besides the pane's own spacing.
    var space: CGFloat = 4

    var body: some View {
        Divider().padding(.vertical, space)
    }
}
