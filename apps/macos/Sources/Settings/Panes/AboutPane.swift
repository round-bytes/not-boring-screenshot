import AppKit
import SwiftUI

/// What the About tab shows besides the controls.
enum AboutInfo {
    static func version(bundle: Bundle = .main) -> String {
        let short = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        return "\(short) (\(build))"
    }

    /// The third-party notices bundled with the app; nil if missing.
    static func acknowledgments(bundle: Bundle = .main) -> String? {
        guard let url = bundle.url(forResource: "THIRD-PARTY-NOTICES", withExtension: "md") else { return nil }
        return try? String(contentsOf: url, encoding: .utf8)
    }
}

struct AboutPane: View {
    weak var actions: AppActions?
    @State private var showsAcknowledgments = false
    private let acknowledgments = AboutInfo.acknowledgments()

    var body: some View {
        Pane {
            PaneRow("") {
                HStack(spacing: 12) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .frame(width: 64, height: 64)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(MainMenu.appName).font(.title3.weight(.semibold))
                        Text("Version \(AboutInfo.version())")
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                }
            }
            PaneRow("Core:") { Text(CoreBridge.version).textSelection(.enabled) }
            PaneRow("Licence:") { Text("MIT") }
            PaneGap()
            PaneRow("Source code:") { Link("GitHub", destination: AppEnvironment.repositoryURL) }
            PaneRow("Feedback:") { Link("Report an Issue", destination: AppEnvironment.issuesURL) }
            if acknowledgments != nil {
                PaneRow("Third-party software:") {
                    Button("Acknowledgments…") { showsAcknowledgments = true }
                }
            }
            PaneGap()
            PaneRow("Permission and keys:") {
                Button("Welcome Guide…") { actions?.showWelcomeGuide() }
            }
            PaneRow("Screen Recording:") {
                Button("Open Permissions…") { actions?.showPermissions() }
            }
        }
        .sheet(isPresented: $showsAcknowledgments) {
            AcknowledgmentsView(text: acknowledgments ?? "")
        }
    }
}

/// The bundled third-party notices, as plain selectable text.
struct AcknowledgmentsView: View {
    let text: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .trailing, spacing: 12) {
            ScrollView {
                Text(text)
                    .font(.system(.body, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
            }
            .background(.background)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            Button("Done") { dismiss() }
                .keyboardShortcut(.defaultAction)
        }
        .padding(16)
        .frame(width: 560, height: 480)
        .closesOnEscape { dismiss() }
    }
}
