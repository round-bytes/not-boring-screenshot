import AppKit
import SwiftUI

/// Advanced › File name › Edit: the pattern, with its elements as chips, the
/// name it gives, and every element to drag or click into it.
struct NameTemplateSheet: View {
    @ObservedObject var settings: AppSettings
    @State private var pattern: String
    @State private var usesUTC: Bool
    @State private var removesIllegal: Bool
    @StateObject private var insertion = TokenInsertion()
    @Environment(\.dismiss) private var dismiss
    /// The moment the example is of.
    private let date: Date

    init(settings: AppSettings, date: Date = Date()) {
        self.settings = settings
        self.date = date
        _pattern = State(initialValue: settings.nameTemplate)
        _usesUTC = State(initialValue: settings.usesUTCInNames)
        _removesIllegal = State(initialValue: settings.removesIllegalCharacters)
    }

    /// The file a full-screen capture taken at `date` would be saved as.
    static func example(_ pattern: String, settings: AppSettings, date: Date, scale: CGFloat, usesUTC: Bool? = nil,
                        removesIllegal: Bool? = nil) -> String {
        let name = NameTemplate(pattern: pattern).name(date: date, kind: .fullscreen, counter: settings.nameCounter,
                                                       timeZone: usesUTC ?? settings.usesUTCInNames ? .gmt : .current,
                                                       source: CaptureSource(appName: MainMenu.appName, windowTitle: String(localized: .settingsNameTitle)),
                                                       removesIllegal: removesIllegal ?? settings.removesIllegalCharacters, random: { "k7m2" })
        return FileNaming.fileName(name, scale: scale, retinaSuffix: settings.retinaSuffix, format: settings.fileFormat)
    }

    /// Stores the pattern; one that says nothing becomes the standard one.
    static func save(_ pattern: String, to settings: AppSettings) {
        let isBlank = pattern.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        settings.nameTemplate = isBlank ? NameTemplate.standard.pattern : pattern
    }

    /// The elements in their two columns.
    private static let columns: [[NameTemplate.Token]] = [
        [.year, .month, .monthName, .day, .weekday, .window, .app], [.hour, .minute, .second, .ampm, .random, .counter, .kind],
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(String(localized: .settingsNamePrompt)).fontWeight(.medium)
            PatternField(text: $pattern, insertion: insertion)
                .frame(height: 44)
                .padding(.top, 13)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(String(localized: .settingsNameExample)).fontWeight(.medium)
                Text(Self.example(pattern, settings: settings, date: date, scale: 1, usesUTC: usesUTC, removesIllegal: removesIllegal))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
            }
            .padding(.top, 13)
            HStack(alignment: .top, spacing: 32) {
                ForEach(Self.columns, id: \.self) { column in
                    VStack(spacing: 13) {
                        ForEach(column, id: \.self) { token in
                            HStack {
                                Text(String(localized: .settingsShortcutsRowLabel(name: token.title))).font(.callout)
                                Spacer()
                                Chip(token: token) { insertion.insert(token.text) }
                            }
                            .frame(height: 22)
                        }
                    }
                    .frame(width: 183)
                }
            }
            .padding(.vertical, 15)
            .frame(maxWidth: .infinity)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
            .padding(.top, 23)
            Toggle(String(localized: .settingsNameRemoveIllegal), isOn: $removesIllegal).padding(.top, 14)
            Toggle(String(localized: .settingsNameUseUtc), isOn: $usesUTC).padding(.top, 8)
            HStack(spacing: 10) {
                Button(String(localized: .settingsShortcutsRestore)) { pattern = NameTemplate.standard.pattern }
                Spacer()
                Button { dismiss() } label: { Text(String(localized: .commonCancel)).frame(width: 64) }.keyboardShortcut(.cancelAction)
                Button {
                    Self.save(pattern, to: settings)
                    settings.usesUTCInNames = usesUTC
                    settings.removesIllegalCharacters = removesIllegal
                    dismiss()
                } label: {
                    Text(String(localized: .commonOk)).frame(width: 46)
                }
                .keyboardShortcut(.defaultAction)
            }
            .padding(.top, 25)
        }
        .padding(panePadding)
        .frame(width: 534)
    }
}

/// An element beside its name: a click puts it into the pattern where the
/// caret is, and it can be dragged there.
private struct Chip: View {
    let token: NameTemplate.Token
    let insert: () -> Void

    var body: some View {
        Button(action: insert) { Image(nsImage: TokenAttachment.picture(of: token)) }
            .buttonStyle(.plain)
            .onDrag { NSItemProvider(object: token.text as NSString) }
            .accessibilityLabel(token.title)
    }
}
