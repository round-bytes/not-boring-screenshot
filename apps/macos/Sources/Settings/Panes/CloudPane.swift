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
            PaneRow(String(localized: .settingsCloudUploadToLabel)) {
                Picker(String(localized: .settingsCloudUploadTo), selection: $model.destination) {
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
            Centred(Toggle(String(localized: .settingsCloudAnyoneWithLink), isOn: $model.sharePublicly))
        }
        Centred(controls)
        if let error = model.driveError {
            Centred(PaneFailure(error))
        }
        if let hint = model.driveHint {
            // The guide beside what is missing, as well as under Advanced.
            Centred(HStack(alignment: .firstTextBaseline) {
                PaneNote(hint)
                Link(String(localized: .settingsCloudSetupGuide), destination: CloudSettingsModel.driveGuideURL)
                    .font(.callout)
                    .accessibilityLabel(String(localized: .settingsCloudDriveSetupGuide))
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
            Working(label: String(localized: .settingsCloudChecking))
        case .notConfigured, .disconnected:
            connect(String(localized: .settingsCloudConnect))
        case .error:
            connect(String(localized: .settingsCloudTryAgain))
        case .connecting:
            HStack {
                Working(label: String(localized: .settingsCloudSigningIn))
                Button(String(localized: .commonCancel)) { model.cancelConnectDrive() }
                    .keyboardShortcut(.cancelAction)
                    .accessibilityLabel(String(localized: .settingsCloudCancelSigningIn))
            }
        case .connected:
            HStack {
                Button(String(localized: .settingsCloudDisconnect)) { Task { await model.disconnectDrive() } }
                    .disabled(model.isDriveBusy)
                    .accessibilityLabel(String(localized: .settingsCloudDisconnectDrive))
                if model.isDriveBusy { Working(label: String(localized: .settingsCloudDisconnecting)) }
            }
        }
    }

    private func connect(_ title: String) -> some View {
        Button(title) { Task { await model.connectDrive() } }
            .disabled(!model.canConnectDrive)
            .keyboardShortcut(savesOnReturn ? nil : .defaultAction)
            .accessibilityLabel(String(localized: .settingsCloudTitleGoogleDrive(title: title)))
    }

    @ViewBuilder
    private var advanced: some View {
        PaneGap()
        PaneRow("") {
            // Only the triangle: the rows it opens are the pane's own, so
            // their labels stay in the label column.
            DisclosureGroup(String(localized: .settingsCloudAdvanced), isExpanded: Binding(get: { model.showsAdvanced }, set: { open in
                // At once, as every other change in the settings window.
                withTransaction(Transaction(animation: nil)) { model.showsAdvanced = open }
            })) { EmptyView() }
        }
        if model.showsAdvanced {
            PaneRow(String(localized: .settingsCloudClientIdLabel)) {
                TextField(String(localized: .settingsCloudClientId), text: $model.clientID)
                    .autocorrectionDisabled()
                    .accessibilityLabel(String(localized: .settingsCloudClientId))
            }
            PaneRow(String(localized: .settingsCloudClientSecretLabel)) {
                SecureField(model.secretPlaceholder, text: $model.clientSecret)
                    .accessibilityLabel(String(localized: .settingsCloudClientSecret))
            }
            PaneRow("") {
                HStack {
                    Button(String(localized: .commonSaveShort)) { Task { await model.saveCredentials() } }
                        .disabled(!model.canSaveCredentials)
                        .keyboardShortcut(savesOnReturn ? .defaultAction : nil)
                        .accessibilityLabel(String(localized: .settingsCloudSaveCredentials))
                    Link(String(localized: .settingsCloudHowToGet), destination: CloudSettingsModel.driveGuideURL)
                        .accessibilityLabel(String(localized: .settingsCloudHowToGetLabel))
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
            Centred(Working(label: String(localized: .settingsCloudChecking)))
        case .connected:
            Centred(PaneNote(model.connectedAddress).textSelection(.enabled))
            Centred(HStack {
                Button(String(localized: .settingsCloudDisconnect)) { Task { await model.disconnectCloud() } }
                    .disabled(model.isCloudBusy)
                    .accessibilityLabel(String(localized: .settingsCloudDisconnectCloud))
                if model.isCloudBusy { Working(label: String(localized: .settingsCloudDisconnecting)) }
            })
            if let error = model.cloudError {
                Centred(PaneFailure(error))
            }
            links
        case .disconnected, .connecting, .error:
            form
        }
    }

    @ViewBuilder
    private var links: some View {
        PaneGap()
        PaneRow(String(localized: .settingsCloudExpiryLabel)) {
            PanePopUp(selection: $model.linkExpiry, title: \.title)
        }
        PaneRow(String(localized: .settingsCloudPasswordLabel)) {
            HStack {
                SecureField(String(localized: .settingsCloudPassword), text: $model.linkPassword)
                    .accessibilityLabel(String(localized: .settingsCloudPassword))
                Button(String(localized: .settingsCloudPasswordSet)) { Task { await model.saveLinkPassword() } }
                    .disabled(model.linkPassword.isEmpty)
                if model.hasLinkPassword {
                    Button(String(localized: .settingsCloudPasswordRemove)) { Task { await model.saveLinkPassword() } }
                        .disabled(!model.linkPassword.isEmpty)
                }
            }
            PaneNote(model.hasLinkPassword ? String(localized: .settingsCloudPasswordOn) : String(localized: .settingsCloudPasswordOff))
            if model.linkPasswordFailed { PaneFailure(String(localized: .settingsCloudPasswordNotSaved)) }
        }
        .task { await model.readLinkPassword() }
    }

    @ViewBuilder
    private var form: some View {
        let connecting = model.cloudStatus == .connecting
        PaneGap()
        PaneRow(String(localized: .settingsCloudServerAddressLabel)) {
            TextField("https://cloud.example.com", text: $model.serverURL)
                .autocorrectionDisabled()
                .disabled(connecting)
                .accessibilityLabel(String(localized: .settingsCloudServerAddress))
        }
        PaneRow(String(localized: .settingsCloudAccessTokenLabel)) {
            SecureField(String(localized: .settingsCloudAccessToken), text: $model.token)
                .disabled(connecting)
                .accessibilityLabel(String(localized: .settingsCloudAccessToken))
        }
        PaneRow("") {
            HStack {
                Button(String(localized: .settingsCloudConnect)) { Task { await model.connectCloud() } }
                    .disabled(!model.canConnectCloud)
                    .keyboardShortcut(.defaultAction)
                    .accessibilityLabel(String(localized: .settingsCloudConnectCloud))
                if connecting { Working(label: String(localized: .settingsCloudConnecting)) }
                Link(String(localized: .settingsCloudHostYourOwn), destination: CloudSettingsModel.cloudGuideURL)
                    .accessibilityLabel(String(localized: .settingsCloudHowToHost))
            }
            if let error = model.cloudError {
                PaneFailure(error)
            }
        }
    }
}
