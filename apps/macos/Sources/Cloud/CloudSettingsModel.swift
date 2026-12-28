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

/// What Settings › Cloud needs of the Not Boring Cloud service.
protocol CloudConnecting: AnyObject {
    func isConfigured() async -> Bool
    func isReady() async -> Bool
    func connect(token: String) async throws -> Instance
    func disconnect() async throws
    func instance() async -> Instance?
    @MainActor func reloadConfiguration()
}

extension DriveService: DriveConnecting {}
extension CloudService: CloudConnecting {}

/// Settings › Cloud: where uploads go, and the account each destination is
/// connected with. Every decision the tab shows is made here (the statuses,
/// what each button does, the sentences); `CloudPane` only shows it.
///
/// Nothing here waits on the main thread: the services answer off it, and the
/// Keychain is read and written through `BlockingCall`. The initialiser reads
/// only `AppSettings`. The settings window tells the model when the tab is
/// shown (`refresh()`) and left (`forgetTypedSecrets()`).
@MainActor
final class CloudSettingsModel: ObservableObject {
    enum DriveStatus: Equatable {
        case checking, notConfigured, disconnected, connecting, connected(email: String?), error(String)
    }

    enum CloudStatus: Equatable {
        /// `name` is empty until the server has said it.
        case checking, disconnected, connecting, connected(name: String), error(String)
    }

    /// Where Google's client secret comes from, as far as `refresh()` knows.
    enum SecretSource: Equatable {
        case none, keychain, build
    }

    // MARK: What the tab says

    static let driveIntro = String(localized: .cloudDriveIntro)
    static let addClientIDFirst = String(localized: .cloudAddClientIdFirst)
    static let addSecretToo = String(localized: .cloudAddSecretToo)
    static let waitingForBrowser = String(localized: .cloudWaitingForBrowser)
    static let secretNotSaved = String(localized: .cloudSecretNotSaved)
    static let couldNotDisconnect = String(localized: .cloudCouldNotDisconnect)
    static let signInCancelled = String(localized: .cloudSignInCancelled)
    static let signInTimedOut = String(localized: .cloudSignInTimedOut)
    static let cloudIntro = String(localized: .cloudIntro)

    /// The guides, on GitHub, on the default branch.
    static let driveGuideURL = AppEnvironment.repositoryURL.appendingPathComponent("blob/main/docs/google-drive-setup.md")
    static let cloudGuideURL = AppEnvironment.repositoryURL.appendingPathComponent("blob/main/cloud/README.md")

    // MARK: State

    @Published var destination: UploadDestinationKind {
        didSet { settings.uploadDestination = destination }
    }
    /// Google Drive uploads are readable by anyone with the link.
    @Published var sharePublicly: Bool {
        didSet { settings.sharePublicly = sharePublicly }
    }
    @Published private(set) var driveStatus: DriveStatus {
        // Not set up: the client ID and secret under Advanced are the way forward.
        didSet { if driveStatus == .notConfigured && oldValue != .notConfigured { showsAdvanced = true } }
    }
    @Published private(set) var cloudStatus: CloudStatus
    /// The fields. The secret and the token are typed only: never filled in
    /// from the Keychain, and emptied once stored.
    @Published var clientID: String
    @Published var clientSecret = ""
    @Published var serverURL: String
    @Published var token = ""
    /// The password of new links, while it is typed.
    @Published var linkPassword = ""
    @Published private(set) var hasLinkPassword = false
    @Published private(set) var linkPasswordFailed = false
    @Published var linkExpiry: LinkExpiry { didSet { settings.cloudLinkExpiry = linkExpiry } }
    /// Whether a client secret exists, and where; learned in `refresh()`.
    @Published private(set) var secretSource: SecretSource = .none
    /// Saving Google's credentials or disconnecting Google Drive.
    @Published private(set) var isDriveBusy = false
    /// Disconnecting from the server.
    @Published private(set) var isCloudBusy = false
    /// Why the last Save did not keep everything; nil when it did.
    @Published private(set) var credentialsMessage: String?
    /// The Google Drive part's Advanced rows (client ID and secret) are open.
    /// The person opens and closes them; the model opens them where they are
    /// the way forward: while Google Drive is not set up, and when Google
    /// refuses the client. Closed by default once it is set up.
    @Published var showsAdvanced = false
    /// Set when a disconnect failed and the account is still kept.
    @Published private(set) var driveDisconnectError: String?
    @Published private(set) var cloudDisconnectError: String?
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
    private let cloud: CloudConnecting
    private let settings: AppSettings
    private let secrets: SecretStore
    /// Supplies the client secret a build carries.
    private let bundle: Bundle
    /// Raised by every action that sets a status, so that an answer which
    /// arrives after a newer action is dropped.
    private var driveAttempt = 0
    private var cloudAttempt = 0

    init(drive: DriveConnecting, cloud: CloudConnecting, settings: AppSettings, secrets: SecretStore, bundle: Bundle = .main) {
        self.drive = drive
        self.cloud = cloud
        self.settings = settings
        self.secrets = secrets
        self.bundle = bundle
        destination = settings.uploadDestination
        sharePublicly = settings.sharePublicly
        clientID = settings.googleClientID
        serverURL = settings.cloudServerURL
        linkExpiry = settings.cloudLinkExpiry
        driveStatus = settings.googleClientID.isEmpty ? .notConfigured : .checking
        cloudStatus = .checking
        showsAdvanced = driveStatus == .notConfigured
    }

    // MARK: Derived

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

    /// What the Not Boring Cloud part says first; a refusal is `cloudError`.
    var cloudSentence: String {
        switch cloudStatus {
        case .connected(let name): name.isEmpty ? String(localized: .cloudConnected) : String(localized: .cloudConnectedTo(server: name))
        default: Self.cloudIntro
        }
    }

    /// The failure shown in the Not Boring Cloud part: a refusal under the
    /// server's fields, or a disconnect that did not happen.
    var cloudError: String? {
        if case .error(let message) = cloudStatus { return message }
        return cloudDisconnectError
    }

    /// The server's address as saved, shown while connected.
    var connectedAddress: String { settings.cloudServerURL }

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

    var canConnectCloud: Bool {
        cloudStatus != .connecting && !isCloudBusy && !Self.trimmed(serverURL).isEmpty && !Self.trimmed(token).isEmpty
    }

    // MARK: Actions

    /// Asks both services where things stand and sets both statuses. A sign-in
    /// that waits for the browser, and a status an action is about to set, are
    /// left alone. The settings window calls this each time the Cloud tab is
    /// shown.
    func refresh() async {
        async let driveDone: Void = refreshDriveUnlessBusy()
        async let cloudDone: Void = refreshCloudUnlessBusy()
        _ = await (driveDone, cloudDone)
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
            outcome = Self.driveRefusal(error).map(DriveStatus.error) ?? .disconnected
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

    /// Saves the address, without spaces or a slash at its end, and connects
    /// to it with the typed token, which is forgotten once the server takes
    /// it. A token kept for the old address is forgotten first. When the
    /// server does not take it, the address saved before is put back, so
    /// text that was never accepted does not stay in the settings.
    func connectCloud() async {
        guard canConnectCloud else { return }
        let address = Self.address(serverURL)
        let typed = Self.trimmed(token)
        let previous = settings.cloudServerURL
        cloudAttempt += 1
        let attempt = cloudAttempt
        cloudStatus = .connecting
        cloudDisconnectError = nil
        serverURL = address
        if await cloud.isReady() {
            try? await cloud.disconnect()
        }
        settings.cloudServerURL = address
        cloud.reloadConfiguration()
        let outcome: CloudStatus
        do {
            let instance = try await cloud.connect(token: typed)
            outcome = .connected(name: Self.name(of: instance, at: address))
            token = ""
        } catch {
            outcome = .error(Self.cloudRefusal(error))
            if settings.cloudServerURL == address {
                settings.cloudServerURL = previous
                cloud.reloadConfiguration()
            }
        }
        guard attempt == cloudAttempt else { return }
        cloudStatus = outcome
        if case .error(let message) = outcome { announce(message) } else { announce(cloudSentence) }
    }

    /// Whether new links ask for a password.
    func readLinkPassword() async {
        hasLinkPassword = settings.cloudLinkHasPassword
    }

    /// Keeps the typed password in the Keychain; with nothing typed, takes it
    /// away.
    func saveLinkPassword() async {
        let secrets = secrets, typed = linkPassword
        do {
            try await BlockingCall.run {
                if typed.isEmpty {
                    try secrets.delete(key: CloudService.linkPasswordKey)
                } else {
                    try secrets.set(key: CloudService.linkPasswordKey, value: typed)
                }
            }
            settings.cloudLinkHasPassword = !typed.isEmpty
            linkPassword = ""
            linkPasswordFailed = false
        } catch {
            linkPasswordFailed = true
        }
        await readLinkPassword()
    }

    func disconnectCloud() async {
        guard case .connected = cloudStatus, !isCloudBusy else { return }
        cloudAttempt += 1
        isCloudBusy = true
        defer { isCloudBusy = false }
        cloudDisconnectError = nil
        do {
            try await cloud.disconnect()
            cloudStatus = .disconnected
        } catch {
            // As for Google: say so only when the token is still kept.
            await refreshCloud()
            if case .connected = cloudStatus {
                cloudDisconnectError = Self.couldNotDisconnect
                announce(Self.couldNotDisconnect)
            }
        }
    }

    /// Empties the secret and token fields and drops the messages about
    /// them. The settings window calls this when the tab is left or the
    /// window closes, so nothing typed stays in memory after that.
    func forgetTypedSecrets() {
        clientSecret = ""
        token = ""
        linkPassword = ""
        credentialsMessage = nil
        driveDisconnectError = nil
        cloudDisconnectError = nil
    }

    // MARK: Refreshing

    private func refreshDriveUnlessBusy() async {
        guard !isDriveBusy else { return }
        await refreshDrive()
    }

    private func refreshCloudUnlessBusy() async {
        guard !isCloudBusy else { return }
        await refreshCloud()
    }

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

    private func refreshCloud() async {
        guard cloudStatus != .connecting else { return }
        let attempt = cloudAttempt
        let ready = await cloud.isReady()
        guard attempt == cloudAttempt else { return }
        guard ready else {
            cloudStatus = .disconnected
            cloudDisconnectError = nil
            return
        }
        // As for Google: connected at once, the name when the server says it.
        let address = settings.cloudServerURL
        if case .connected = cloudStatus {} else { cloudStatus = .connected(name: "") }
        let instance = await cloud.instance()
        guard attempt == cloudAttempt, case .connected = cloudStatus else { return }
        cloudStatus = .connected(name: Self.name(of: instance, at: address))
    }

    /// Where the client secret comes from, as `GoogleCredentials.clientSecret`
    /// decides (the Keychain's, else the build's), with one Keychain read off
    /// the main thread. Only the answer leaves that thread.
    private func findSecret() async -> SecretSource {
        let secrets = self.secrets
        let bundle = self.bundle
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
    /// What the core asks of a server's address.
    static let unusableAddress = String(localized: .cloudUnusableAddress)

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
        case .NotConfigured, .NotConnected, .ReconnectRequired, .StateMismatch, .QuotaExceeded, .TooLarge, .UnsupportedType,
             .Server, .Io, .Store, nil:
            String(localized: .cloudCouldNotConnect)
        }
    }

    /// Ours, chosen by case; nothing from the error's payload. Every case is
    /// listed, as for Google.
    static func cloudRefusal(_ error: Error) -> String {
        switch error as? CloudError {
        case .NotConfigured: unusableAddress
        case .AccessDenied: String(localized: .cloudTokenRefused)
        case .Network: String(localized: .cloudNoConnection)
        case .NotConnected, .ReconnectRequired, .ClientRejected, .Cancelled, .TimedOut, .StateMismatch, .QuotaExceeded, .TooLarge,
             .UnsupportedType, .Server, .Io, .Store, nil:
            String(localized: .cloudCouldNotConnect)
        }
    }

    // MARK: Helpers

    private nonisolated static func trimmed(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Without surrounding spaces and without slashes at the end.
    private static func address(_ text: String) -> String {
        var address = trimmed(text)
        while address.hasSuffix("/") { address.removeLast() }
        return address
    }

    /// The server's own name; its host when it did not answer or has none.
    private static func name(of instance: Instance?, at address: String) -> String {
        if let name = instance.map({ trimmed($0.name) }), !name.isEmpty { return name }
        return URL(string: address)?.host(percentEncoded: false) ?? address
    }
}
