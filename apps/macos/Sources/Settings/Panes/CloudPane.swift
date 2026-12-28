import AppKit
import SwiftUI

/// Settings › Cloud: where uploads go, and the account each destination is
/// connected with. Shows `CloudSettingsModel` and hands it every press; it
/// decides nothing itself. The settings window, not this view, tells the
/// model when the tab is shown and left.
struct CloudPane: View {
    @ObservedObject var model: CloudSettingsModel

    var body: some View {
        Pane {
            PaneRow("Upload to:") {
                Picker("Upload to", selection: $model.destination) {
                    ForEach(UploadDestinationKind.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }
            PaneGap()
            switch model.destination {
            case .googleDrive: GoogleDriveRows(model: model)
            case .notBoringCloud: NotBoringCloudRows(model: model)
            }
        }
    }
}

/// The top of a destination's part, centred: its glyph and what it says.
private struct Heading: View {
    let glyph: Icon.Role
    let sentence: String

    var body: some View {
        Image(nsImage: Icon.image(glyph, "", for: .paneHero) ?? NSImage())
            .renderingMode(.template)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)
            .accessibilityHidden(true)
        Centred(Text(sentence))
    }
}

/// `content` in the middle of the pane, wrapping at the pane's sentence width.
private struct Centred<Content: View>: View {
    let content: Content

    init(_ content: Content) { self.content = content }

    var body: some View {
        content
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: paneSentenceWidth)
            .frame(maxWidth: .infinity)
    }
}

/// A small spinner for work under way, named for VoiceOver.
private struct Working: View {
    let label: String

    var body: some View {
        ProgressView()
            .controlSize(.small)
            .accessibilityLabel(label)
    }
}

/// The Google Drive part: the account, centred, then Advanced.
private struct GoogleDriveRows: View {
    @ObservedObject var model: CloudSettingsModel

    /// Return saves while Advanced is open with something to save, and
    /// otherwise presses the account's own button.
    private var savesOnReturn: Bool { model.showsAdvanced && model.canSaveCredentials }

    var body: some View {
        Heading(glyph: .googleDrive, sentence: model.driveSentence)
        if case .connected = model.driveStatus {
            Centred(Toggle("Anyone with the link can view", isOn: $model.sharePublicly))
        }
        Centred(controls)
        if let error = model.driveError {
            Centred(PaneFailure(error))
        }
        if let hint = model.driveHint {
            // The guide beside what is missing, as well as under Advanced.
            Centred(HStack(alignment: .firstTextBaseline) {
                PaneNote(hint)
                Link("Set-up guide", destination: CloudSettingsModel.driveGuideURL)
                    .font(.callout)
                    .accessibilityLabel("Google Drive set-up guide")
            })
        }
        // While checking there is nothing to press yet.
        if model.driveStatus != .checking {
            advanced
        }
    }

    @ViewBuilder
    private var controls: some View {
        switch model.driveStatus {
        case .checking:
            Working(label: "Checking")
        case .notConfigured, .disconnected:
            connect("Connect")
        case .error:
            connect("Try Again")
        case .connecting:
            HStack {
                Working(label: "Signing in")
                Button("Cancel") { model.cancelConnectDrive() }
                    .keyboardShortcut(.cancelAction)
                    .accessibilityLabel("Cancel signing in")
            }
        case .connected:
            HStack {
                Button("Disconnect") { Task { await model.disconnectDrive() } }
                    .disabled(model.isDriveBusy)
                    .accessibilityLabel("Disconnect Google Drive")
                if model.isDriveBusy { Working(label: "Disconnecting") }
            }
        }
    }

    private func connect(_ title: String) -> some View {
        Button(title) { Task { await model.connectDrive() } }
            .disabled(!model.canConnectDrive)
            .keyboardShortcut(savesOnReturn ? nil : .defaultAction)
            .accessibilityLabel("\(title), Google Drive")
    }

    @ViewBuilder
    private var advanced: some View {
        PaneGap()
        PaneRow("") {
            // Only the triangle: the rows it opens are the pane's own, so
            // their labels stay in the label column.
            DisclosureGroup("Advanced", isExpanded: Binding(get: { model.showsAdvanced }, set: { open in
                // At once, as every other change in the settings window.
                withTransaction(Transaction(animation: nil)) { model.showsAdvanced = open }
            })) { EmptyView() }
        }
        if model.showsAdvanced {
            PaneRow("Client ID:") {
                TextField("Client ID", text: $model.clientID)
                    .autocorrectionDisabled()
                    .accessibilityLabel("Client ID")
            }
            PaneRow("Client secret:") {
                SecureField(model.secretPlaceholder, text: $model.clientSecret)
                    .accessibilityLabel("Client secret")
            }
            PaneRow("") {
                HStack {
                    Button("Save") { Task { await model.saveCredentials() } }
                        .disabled(!model.canSaveCredentials)
                        .keyboardShortcut(savesOnReturn ? .defaultAction : nil)
                        .accessibilityLabel("Save client ID and secret")
                    Link("How to get these", destination: CloudSettingsModel.driveGuideURL)
                        .accessibilityLabel("How to get a client ID and secret")
                }
                if let message = model.credentialsMessage {
                    PaneFailure(message)
                }
            }
        }
    }
}

/// The Not Boring Cloud part: the server, centred, then its address and
/// token while not connected.
private struct NotBoringCloudRows: View {
    @ObservedObject var model: CloudSettingsModel

    var body: some View {
        Heading(glyph: .notBoringCloud, sentence: model.cloudSentence)
        switch model.cloudStatus {
        case .checking:
            Centred(Working(label: "Checking"))
        case .connected:
            Centred(PaneNote(model.connectedAddress).textSelection(.enabled))
            Centred(HStack {
                Button("Disconnect") { Task { await model.disconnectCloud() } }
                    .disabled(model.isCloudBusy)
                    .accessibilityLabel("Disconnect Not Boring Cloud")
                if model.isCloudBusy { Working(label: "Disconnecting") }
            })
            if let error = model.cloudError {
                Centred(PaneFailure(error))
            }
        case .disconnected, .connecting, .error:
            form
        }
    }

    @ViewBuilder
    private var form: some View {
        let connecting = model.cloudStatus == .connecting
        PaneGap()
        PaneRow("Server address:") {
            TextField("https://cloud.example.com", text: $model.serverURL)
                .autocorrectionDisabled()
                .disabled(connecting)
                .accessibilityLabel("Server address")
        }
        PaneRow("Access token:") {
            SecureField("Access token", text: $model.token)
                .disabled(connecting)
                .accessibilityLabel("Access token")
        }
        PaneRow("") {
            HStack {
                Button("Connect") { Task { await model.connectCloud() } }
                    .disabled(!model.canConnectCloud)
                    .keyboardShortcut(.defaultAction)
                    .accessibilityLabel("Connect, Not Boring Cloud")
                if connecting { Working(label: "Connecting") }
                Link("Host your own", destination: CloudSettingsModel.cloudGuideURL)
                    .accessibilityLabel("How to host your own server")
            }
            if let error = model.cloudError {
                PaneFailure(error)
            }
        }
    }
}
