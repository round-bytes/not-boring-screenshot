import AppKit
import SwiftUI

/// Advanced › File name › Edit…: the pattern, a button per token, and the
/// name it gives.
struct NameTemplateSheet: View {
    @ObservedObject var settings: AppSettings
    @State private var pattern: String
    @State private var usesUTC: Bool
    @StateObject private var insertion = TokenInsertion()
    @Environment(\.dismiss) private var dismiss
    /// The moment the example is of.
    private let date: Date

    init(settings: AppSettings, date: Date = Date()) {
        self.settings = settings
        self.date = date
        _pattern = State(initialValue: settings.nameTemplate)
        _usesUTC = State(initialValue: settings.usesUTCInNames)
    }

    /// The file a full-screen capture taken at `date` would be saved as.
    static func example(_ pattern: String, settings: AppSettings, date: Date, scale: CGFloat, usesUTC: Bool? = nil) -> String {
        let name = NameTemplate(pattern: pattern).name(date: date, kind: .fullscreen, counter: settings.nameCounter,
                                                       timeZone: usesUTC ?? settings.usesUTCInNames ? .gmt : .current)
        return FileNaming.fileName(name, scale: scale, retinaSuffix: settings.retinaSuffix, format: settings.fileFormat)
    }

    /// Stores the pattern; one that says nothing becomes the standard one.
    static func save(_ pattern: String, to settings: AppSettings) {
        let isBlank = pattern.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        settings.nameTemplate = isBlank ? NameTemplate.standard.pattern : pattern
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(String(localized: .settingsNameTitle)).font(.headline)
            PatternField(text: $pattern, insertion: insertion)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                ForEach(NameTemplate.tokens, id: \.token) { token, meaning in
                    Button { insertion.insert(token) } label: {
                        Text(token.trimmingCharacters(in: CharacterSet(charactersIn: "{}")).capitalized).frame(maxWidth: .infinity)
                    }
                    .help(meaning)
                    .accessibilityHint(meaning)
                }
            }
            Toggle(String(localized: .settingsNameUseUtc), isOn: $usesUTC)
            VStack(alignment: .leading, spacing: 2) {
                Text(String(localized: .settingsNameExample)).font(.callout).foregroundStyle(.secondary)
                Text(Self.example(pattern, settings: settings, date: date, scale: NSScreen.main?.backingScaleFactor ?? 2, usesUTC: usesUTC))
                    .lineLimit(2, reservesSpace: true)
                    .textSelection(.enabled)
            }
            HStack {
                Button(String(localized: .commonReset)) { pattern = NameTemplate.standard.pattern }
                    .disabled(pattern == NameTemplate.standard.pattern)
                Spacer()
                Button(String(localized: .commonCancel)) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(String(localized: .commonSaveShort)) {
                    Self.save(pattern, to: settings)
                    settings.usesUTCInNames = usesUTC
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(panePadding)
        .frame(width: 460)
    }
}

/// Puts tokens into the pattern where the caret is.
@MainActor
final class TokenInsertion: ObservableObject {
    weak var field: NSTextField?

    func insert(_ token: String) {
        guard let field else { return }
        if field.currentEditor() == nil {
            // Not being typed in: the token goes at the end.
            field.window?.makeFirstResponder(field)
            field.currentEditor()?.selectedRange = NSRange(location: field.stringValue.utf16.count, length: 0)
        }
        guard let editor = field.currentEditor() as? NSTextView else { return }
        editor.insertText(token, replacementRange: editor.selectedRange())
    }
}

private struct PatternField: NSViewRepresentable {
    @Binding var text: String
    let insertion: TokenInsertion

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField(string: text)
        field.delegate = context.coordinator
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.setAccessibilityLabel(String(localized: .settingsNamePattern))
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        insertion.field = field
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.text = $text
        if field.stringValue != text { field.stringValue = text }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var text: Binding<String>
        init(text: Binding<String>) { self.text = text }
        func controlTextDidChange(_ notification: Notification) {
            if let field = notification.object as? NSTextField { text.wrappedValue = field.stringValue }
        }
    }
}
