import AppKit

/// What Settings › Cloud needs of the Google Drive service.
protocol DriveConnecting: AnyObject {
    func isConfigured() async -> Bool
    func isReady() async -> Bool
    func connect() async throws -> Account
    func cancelConnect()
    func disconnect() async throws
    func account() async -> Account?
    @MainActor func reloadConfiguration()
}

extension DriveService: DriveConnecting {}

/// Settings › Cloud: the Google account uploads go to. Every decision the tab shows is made here (the statuses,
/// what each button does, the sentences); `CloudPane` only shows it.
///
/// Nothing here waits on the main thread: the service answers off it, and the
/// Keychain is read and written through `BlockingCall`. The initialiser reads
/// only `AppSettings`. The settings window tells the model when the tab is
/// shown (`refresh()`) and left (`forgetTypedSecrets()`).
@MainActor
final class CloudSettingsModel: ObservableObject {
    enum DriveStatus: Equatable {
        case checking, notConfigured, disconnected, connecting, connected(email: String?), error(String)
    }

    /// Where Google's client secret comes from, as far as `refresh()` knows.
    enum SecretSource: Equatable {
        case none, keychain, build
    }

    // MARK: What the tab says

    /// Whether captures can be uploaded.
    var isConnected: Bool {
        if case .connected = driveStatus { true } else { false }
    }

    static let driveIntro = String(localized: .cloudDriveIntro)
    static let addClientIDFirst = String(localized: .cloudAddClientIdFirst)
    static let addSecretToo = String(localized: .cloudAddSecretToo)
    static let waitingForBrowser = String(localized: .cloudWaitingForBrowser)
    static let secretNotSaved = String(localized: .cloudSecretNotSaved)
    static let couldNotDisconnect = String(localized: .cloudCouldNotDisconnect)
    static let signInCancelled = String(localized: .cloudSignInCancelled)
    static let signInTimedOut = String(localized: .cloudSignInTimedOut)

    /// The guide, on GitHub, on the default branch.
    static let driveGuideURL = AppEnvironment.repositoryURL.appendingPathComponent("blob/main/docs/google-drive-setup.md")

    // MARK: State

    /// Google Drive uploads are readable by anyone with the link.
    @Published var sharePublicly: Bool {
        didSet { settings.sharePublicly = sharePublicly }
    }
    @Published private(set) var driveStatus: DriveStatus {
        // Not set up: the client ID and secret under Advanced are the way forward.
        didSet { if driveStatus == .notConfigured && oldValue != .notConfigured { showsAdvanced = true } }
    }
    /// The fields. The secret is typed only: never filled in from the
    /// Keychain, and emptied once stored.
    @Published var clientID: String
    @Published var clientSecret = ""
    /// Whether a client secret exists, and where; learned in `refresh()`.
    @Published private(set) var secretSource: SecretSource = .none
    /// Saving Google's credentials or disconnecting Google Drive.
    @Published private(set) var isDriveBusy = false
    /// Why the last Save did not keep everything; nil when it did.
    @Published private(set) var credentialsMessage: String?
    /// The Google Drive part's Advanced rows (client ID and secret) are open.
    /// The person opens and closes them; the model opens them where they are
    /// the way forward: while Google Drive is not set up, and when Google
    /// refuses the client. Closed by default once it is set up.
    @Published var showsAdvanced = false
    /// Set when a disconnect failed and the account is still kept.
    @Published private(set) var driveDisconnectError: String?
    /// Tells VoiceOver what changed. The app's posts an announcement; tests
    /// put their own.
    var announce: @MainActor (String) -> Void = CloudSettingsModel.postAnnouncement
    /// Told when a Google sign-in ends in the browser, connected or refused.
    /// Not when it timed out, minutes after Connect, when the person may be
    /// at work elsewhere; nor when cancelled in the tab, where the person is
    /// already. The settings window brings itself forward; the model knows
    /// no windows.
    var onSignInEnded: (@MainActor () -> Void)?

    private let drive: DriveConnecting
    let settings: AppSettings
    private let secrets: SecretStore
    /// Supplies the client secret a build carries.
    private let bundle: Bundle
    /// Raised by every action that sets a status, so that an answer which
    /// arrives after a newer action is dropped.
    private var driveAttempt = 0

    init(drive: DriveConnecting, settings: AppSettings, secrets: SecretStore, bundle: Bundle = .main) {
        self.drive = drive
        self.settings = settings
        self.secrets = secrets
        self.bundle = bundle
        sharePublicly = settings.sharePublicly
        clientID = settings.googleClientID
        driveStatus = settings.googleClientID.isEmpty ? .notConfigured : .checking
        showsAdvanced = driveStatus == .notConfigured
    }

    // MARK: Derived

    /// The build carries the Google client: the tab then offers only the
    /// sign-in, without the client ID and secret.
    var usesBuiltInClient: Bool { GoogleCredentials.isBuiltIn(settings.googleClientID, bundle: bundle) }

    /// What the Google Drive part says in its state; a refusal is `driveError`.
    var driveSentence: String {
        switch driveStatus {
        case .checking, .notConfigured, .disconnected, .error: Self.driveIntro
        case .connecting: Self.waitingForBrowser
        case .connected(let email): email.flatMap { $0.isEmpty ? nil : String(localized: .cloudConnectedAs(account: $0)) } ?? String(localized: .cloudConnected)
        }
    }

    /// What Google Drive needs before Connect can work; nil when nothing.
    var driveHint: String? {
        guard driveStatus == .notConfigured else { return nil }
        if !settings.googleClientID.isEmpty && secretSource == .none { return Self.addSecretToo }
        return Self.addClientIDFirst
    }

    /// The failure shown in the Google Drive part: a refused sign-in, or a
    /// disconnect that did not happen.
    var driveError: String? {
        if case .error(let message) = driveStatus { return message }
        return driveDisconnectError
    }

    /// The secret field is never filled in; its placeholder says whether a
    /// secret is already there.
    var secretPlaceholder: String {
        switch secretSource {
        case .keychain: String(localized: .cloudKeychainSaved)
        case .build: String(localized: .cloudSuppliedByBuild)
        case .none: String(localized: .settingsCloudClientSecret)
        }
    }

    /// The fields hold credentials other than those saved.
    var credentialsChanged: Bool {
        Self.trimmed(clientID) != settings.googleClientID || !Self.trimmed(clientSecret).isEmpty
    }

    /// Not while a sign-in waits: reloading the configuration would end it.
    var canSaveCredentials: Bool {
        credentialsChanged && driveStatus != .connecting && !isDriveBusy
    }

    /// Connect, or Try Again after a refusal.
    var canConnectDrive: Bool {
        guard !isDriveBusy else { return false }
        switch driveStatus {
        case .disconnected, .error: return true
        default: return false
        }
    }

    // MARK: Actions

    /// Asks the service where things stand and sets the status. A sign-in that
    /// waits for the browser, and a status an action is about to set, are left
    /// alone. The settings window calls this each time the Cloud tab is
    /// shown.
    func refresh() async {
        guard !isDriveBusy else { return }
        await refreshDrive()
    }

    /// Stores the client secret when one is typed (an empty field leaves the
    /// stored one as it is), then the client ID, then makes the Drive service
    /// use them. A secret the Keychain refuses changes nothing: the ID stays
    /// as it was, so it never runs with another secret. A sign-in made with
    /// the old credentials is ended first, with that client, so Google
    /// forgets it.
    func saveCredentials() async {
        guard canSaveCredentials else { return }
        let id = Self.trimmed(clientID)
        let secret = Self.trimmed(clientSecret)
        driveAttempt += 1
        isDriveBusy = true
        defer { isDriveBusy = false }
        credentialsMessage = nil
        driveDisconnectError = nil
        if !secret.isEmpty {
            let secrets = self.secrets
            do {
                try await BlockingCall.run { try secrets.set(key: GoogleCredentials.secretKey, value: secret) }
                clientSecret = ""
            } catch {
                credentialsMessage = Self.secretNotSaved
                announce(Self.secretNotSaved)
                return
            }
        }
        if await drive.isReady() {
            try? await drive.disconnect()
        }
        settings.googleClientID = id
        clientID = settings.googleClientID
        drive.reloadConfiguration()
        await refreshDrive()
    }

    /// Opens Google's sign-in in the browser and waits for it. Ignored while
    /// one waits already: a second would end the first.
    func connectDrive() async {
        guard canConnectDrive else { return }
        driveAttempt += 1
        let attempt = driveAttempt
        driveStatus = .connecting
        driveDisconnectError = nil
        let outcome: DriveStatus
        do {
            let account = try await drive.connect()
            outcome = .connected(email: account.email)
        } catch {
            let refusal = Self.driveRefusal(error)
            outcome = (refusal == Self.clientRejected && usesBuiltInClient ? Self.builtInClientRejected : refusal)
                .map(DriveStatus.error) ?? .disconnected
        }
        guard attempt == driveAttempt else { return }
        driveStatus = outcome
        // The client ID and secret are what to look at.
        if outcome == .error(Self.clientRejected) { showsAdvanced = true }
        switch outcome {
        case .error(let message): announce(message)
        case .disconnected: announce(Self.signInCancelled)
        default: announce(driveSentence)
        }
        if outcome != .disconnected, outcome != .error(Self.signInTimedOut) { onSignInEnded?() }
    }

    /// Ends the sign-in that waits; `connectDrive` then returns to disconnected.
    func cancelConnectDrive() {
        guard driveStatus == .connecting else { return }
        drive.cancelConnect()
    }

    func disconnectDrive() async {
        guard case .connected = driveStatus, !isDriveBusy else { return }
        driveAttempt += 1
        isDriveBusy = true
        defer { isDriveBusy = false }
        driveDisconnectError = nil
        do {
            try await drive.disconnect()
            driveStatus = .disconnected
        } catch {
            // The service forgets the sign-in on this Mac before it tells
            // Google, so it is usually gone all the same: show what is true,
            // and say so only when the account is still kept.
            await refreshDrive()
            if case .connected = driveStatus {
                driveDisconnectError = Self.couldNotDisconnect
                announce(Self.couldNotDisconnect)
            }
        }
    }

    /// Empties the secret field and drops the messages about it. The settings window calls this when the tab is left or the
    /// window closes, so nothing typed stays in memory after that.
    func forgetTypedSecrets() {
        clientSecret = ""
        credentialsMessage = nil
        driveDisconnectError = nil
    }

    // MARK: Refreshing

    private func refreshDrive() async {
        guard driveStatus != .connecting else { return }
        let attempt = driveAttempt
        let configured = await drive.isConfigured()
        var ready = false
        if configured { ready = await drive.isReady() }
        let source = await findSecret()
        guard attempt == driveAttempt else { return }
        secretSource = source
        // Without a secret Google refuses the sign-in at its last step, so
        // Connect waits for one.
        guard configured, source != .none else {
            driveStatus = .notConfigured
            driveDisconnectError = nil
            return
        }
        guard ready else {
            driveStatus = .disconnected
            driveDisconnectError = nil
            return
        }
        // Connected at once, from the Keychain alone; the address follows
        // from Google, which can take long or not answer at all.
        if case .connected = driveStatus {} else { driveStatus = .connected(email: nil) }
        let account = await drive.account()
        guard attempt == driveAttempt, case .connected = driveStatus, let account else { return }
        driveStatus = .connected(email: account.email)
    }

    /// Where the client secret comes from, as `GoogleCredentials.clientSecret`
    /// decides (the Keychain's, else the build's), with one Keychain read off
    /// the main thread. Only the answer leaves that thread.
    private func findSecret() async -> SecretSource {
        let secrets = self.secrets
        let bundle = self.bundle
        if usesBuiltInClient { return .build }
        let source = try? await BlockingCall.run { () -> SecretSource in
            if !Self.trimmed(secrets.get(key: GoogleCredentials.secretKey) ?? "").isEmpty { return .keychain }
            let built = bundle.object(forInfoDictionaryKey: GoogleCredentials.bundledSecretKey) as? String ?? ""
            return Self.trimmed(built).isEmpty ? .none : .build
        }
        return source ?? .none
    }

    /// Asks VoiceOver to say `text` now.
    static func postAnnouncement(_ text: String) {
        let element: Any
        if let window = NSApp.keyWindow ?? NSApp.mainWindow { element = window } else { element = NSApp as Any }
        NSAccessibility.post(element: element, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    // MARK: Sentences for refusals

    static let clientRejected = String(localized: .cloudClientRejected)
    /// The same refusal when the person has no client ID or secret to check.
    static let builtInClientRejected = String(localized: .cloudBuiltInClientRejected)

    /// Ours, chosen by case; nothing from the error's payload. nil for a
    /// sign-in that was cancelled, which needs no message. Every case is
    /// listed, so a new one has to be given its sentence.
    static func driveRefusal(_ error: Error) -> String? {
        switch error as? CloudError {
        case .Cancelled: nil
        case .TimedOut: signInTimedOut
        case .AccessDenied: String(localized: .cloudAccessDenied)
        case .Network: String(localized: .cloudNoConnection)
        case .ClientRejected: clientRejected
        case .NotConfigured, .NotConnected, .ReconnectRequired, .StateMismatch, .QuotaExceeded,
             .Server, .Io, .Store, nil:
            String(localized: .cloudCouldNotConnect)
        }
    }

    // MARK: Helpers

    private nonisolated static func trimmed(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

}
