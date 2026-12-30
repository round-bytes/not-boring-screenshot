import SwiftUI

struct AdvancedPane: View {
    @ObservedObject var settings: AppSettings
    @State private var editsName = false

    /// Automatic, then every language this version of macOS reads, by name.
    private static let languages: [(title: String, value: String?)] = [(String(localized: .settingsAdvancedDetectAutomatically), nil)]
        + VisionTextRecognizer.languages.map { (Locale.current.localizedString(forIdentifier: $0) ?? $0, $0) }
        .sorted { $0.0.localizedStandardCompare($1.0) == .orderedAscending }

    var body: some View {
        Pane(spacing: 13) {
            PaneRow(String(localized: .settingsAdvancedFileName)) {
                Button { editsName = true } label: { Text(String(localized: .settingsAdvancedEdit)).frame(minWidth: 40) }
                    .accessibilityLabel(String(localized: .settingsAdvancedEditFileName))
                Toggle(String(localized: .settingsAdvancedAskForName), isOn: $settings.askForNameAfterCapture)
                Toggle(String(localized: .settingsAdvancedRetinaSuffix), isOn: $settings.retinaSuffix)
                PaneNote(String(localized: .settingsAdvancedRetinaSuffixNote))
            }
            PaneLine(space: 2)
            PaneRow(String(localized: .settingsAdvancedCopyToClipboard)) {
                PanePopUp(selection: $settings.clipboardMode, title: \.title, width: 224)
                PaneNote(String(localized: .settingsAdvancedCopyToClipboardNote))
            }
            PaneLine(space: 2)
            PaneRow(String(localized: .settingsAdvancedPinned)) {
                HStack(spacing: 12) {
                    Toggle(String(localized: .settingsAdvancedRoundedCorners), isOn: $settings.pinRoundedCorners)
                    Toggle(String(localized: .commonShadow), isOn: $settings.pinShadow)
                    Toggle(String(localized: .settingsAdvancedBorder), isOn: $settings.pinBorder)
                }
            }
            PaneLine(space: 2)
            PaneRow(String(localized: .settingsAdvancedKeepHistory)) {
                PaneStops(selection: $settings.historyRetention, title: \.title, width: 250)
                PaneNote(String(localized: .settingsAdvancedKeepHistoryNote))
            }
            PaneLine(space: 2)
            PaneRow(String(localized: .settingsAdvancedAllInOneLabel)) {
                Toggle(String(localized: .settingsRememberLastSelection), isOn: $settings.rememberAllInOneSelection)
            }
            PaneLine(space: 2)
            PaneRow(String(localized: .settingsAdvancedTextRecognition)) {
                Text(String(localized: .settingsAdvancedLanguageLabel)).font(.subheadline).foregroundStyle(.secondary)
                PanePopUp(selection: Binding(get: { VisionTextRecognizer.usable(settings.ocrLanguage) }, set: { settings.ocrLanguage = $0 }),
                          options: Self.languages)
                    .accessibilityLabel(String(localized: .settingsAdvancedLanguage))
                HStack(spacing: 12) {
                    Toggle(String(localized: .settingsAdvancedKeepLineBreaks), isOn: $settings.ocrKeepLineBreaks)
                    Toggle(String(localized: .settingsAdvancedDetectLinks), isOn: $settings.ocrDetectLinks)
                }
            }
            PaneLine(space: 2)
            PaneRow(String(localized: .settingsAdvancedApiLabel)) {
                Toggle(String(localized: .settingsAdvancedApi), isOn: $settings.urlAPIEnabled)
                PaneNote(String(localized: .settingsAdvancedApiNote))
            }
        }
        .sheet(isPresented: $editsName) { NameTemplateSheet(settings: settings) }
    }
}
