import AppKit
import SwiftUI

/// Settings › Cloud: the Google account uploads go to. Shows `CloudSettingsModel` and hands it every press; it
/// decides nothing itself. The settings window, not this view, tells the
/// model when the tab is shown and left.
struct CloudPane: View {
    @ObservedObject var model: CloudSettingsModel

    var body: some View {
        Pane {
            GoogleDriveRows(model: model)
            if model.isConnected { UploadRows(settings: model.settings) }
        }
    }
}

/// How anything is uploaded.
private struct UploadRows: View {
    @ObservedObject var settings: AppSettings

    var body: some View {
        PaneLine()
        PaneRow(String(localized: .settingsUploadQuality)) {
            PanePopUp(selection: $settings.uploadQuality, title: \.title)
            PaneNote(String(localized: .settingsUploadQualityNote))
        }
        PaneRow(String(localized: .settingsUploadLink)) {
            Toggle(String(localized: .settingsUploadLinkEarly), isOn: $settings.copyLinkWhenUploadStarts)
        }
        PaneRow(String(localized: .settingsUploadMenuBar)) {
            Toggle(String(localized: .settingsUploadRecent), isOn: $settings.showRecentUploads)
        }
    }
}

/// The top of the pane, centred: its glyph and what it says.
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

/// The account, centred, then Advanced unless the build
/// carries the Google client.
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
        if model.driveStatus != .checking && !model.usesBuiltInClient {
            advanced
        }
    }

    @ViewBuilder
    private var controls: some View {
        switch model.driveStatus {
        case .checking:
            Working(label: String(localized: .settingsCloudChecking))
        case .notConfigured, .disconnected:
            connect(String(localized: .settingsCloudSignInWithGoogle))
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
