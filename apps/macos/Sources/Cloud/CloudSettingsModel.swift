import Foundation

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
/// only `AppSettings`.
@MainActor
final class CloudSettingsModel: ObservableObject {
    enum DriveStatus: Equatable {
        case checking, notConfigured, disconnected, connecting, connected(email: String?), error(String)
    }

    enum CloudStatus: Equatable {
        /// `name` is empty until the server has said it.
        case checking, disconnected, connecting, connected(name: String), error(String)
    }

    // MARK: What the tab says

    static let driveIntro = "Uploads go to a “Not Boring Screenshot” folder in your own Google Drive. The app can only see files it put there."
    static let addClientIDFirst = "Add a client ID under Advanced first."
    static let waitingForBrowser = "Waiting for the browser…"
    static let secretNotSaved = "The client secret could not be saved."
    static let cloudIntro = "A small server you host yourself. Links open a page that shows the capture."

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
    @Published private(set) var driveStatus: DriveStatus
    @Published private(set) var cloudStatus: CloudStatus
    /// The fields. The secret and the token are typed only: never filled in
    /// from the Keychain, and emptied once stored.
    @Published var clientID: String
    @Published var clientSecret = ""
    @Published var serverURL: String
    @Published var token = ""
    /// Whether the Keychain holds a client secret, learned in `refresh()`.
    @Published private(set) var hasStoredSecret = false
    /// Saving Google's credentials or disconnecting Google Drive.
    @Published private(set) var isDriveBusy = false
    /// Disconnecting from the server.
    @Published private(set) var isCloudBusy = false
    /// Why the last Save did not keep everything; nil when it did.
    @Published private(set) var credentialsMessage: String?

    private let drive: DriveConnecting
    private let cloud: CloudConnecting
    private let settings: AppSettings
    private let secrets: SecretStore
    /// Raised by every action that sets a status, so that an answer which
    /// arrives after a newer action is dropped.
    private var driveAttempt = 0
    private var cloudAttempt = 0

    init(drive: DriveConnecting, cloud: CloudConnecting, settings: AppSettings, secrets: SecretStore) {
        self.drive = drive
        self.cloud = cloud
        self.settings = settings
        self.secrets = secrets
        destination = settings.uploadDestination
        sharePublicly = settings.sharePublicly
        clientID = settings.googleClientID
        serverURL = settings.cloudServerURL
        driveStatus = settings.googleClientID.isEmpty ? .notConfigured : .checking
        cloudStatus = .checking
    }

    // MARK: Derived

    /// What the Google Drive part says in its state.
    var driveSentence: String {
        switch driveStatus {
        case .checking, .notConfigured, .disconnected: Self.driveIntro
        case .connecting: Self.waitingForBrowser
        case .connected(let email): email.flatMap { $0.isEmpty ? nil : "Connected as \($0)" } ?? "Connected"
        case .error(let message): message
        }
    }

    /// What the Not Boring Cloud part says first; a refusal is `cloudError`.
    var cloudSentence: String {
        switch cloudStatus {
        case .connected(let name): name.isEmpty ? "Connected" : "Connected to \(name)"
        default: Self.cloudIntro
        }
    }

    /// The refusal shown under the server's fields.
    var cloudError: String? {
        if case .error(let message) = cloudStatus { return message }
        return nil
    }

    /// The server's address as saved, shown while connected.
    var connectedAddress: String { settings.cloudServerURL }

    var secretPlaceholder: String { hasStoredSecret ? "Saved" : "Client secret" }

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
    /// left alone. The pane calls this whenever it appears.
    func refresh() async {
        async let driveDone: Void = refreshDriveUnlessBusy()
        async let cloudDone: Void = refreshCloudUnlessBusy()
        _ = await (driveDone, cloudDone)
    }

    /// Stores the client ID, and the client secret when one is typed (an empty
    /// field leaves the stored one as it is), then makes the Drive service use
    /// them. A sign-in made with the old credentials is ended first, with
    /// those credentials, so Google forgets it.
    func saveCredentials() async {
        guard canSaveCredentials else { return }
        let id = Self.trimmed(clientID)
        let secret = Self.trimmed(clientSecret)
        driveAttempt += 1
        isDriveBusy = true
        defer { isDriveBusy = false }
        credentialsMessage = nil
        if await drive.isReady() {
            try? await drive.disconnect()
        }
        settings.googleClientID = id
        clientID = settings.googleClientID
        if !secret.isEmpty {
            let secrets = self.secrets
            do {
                try await BlockingCall.run { try secrets.set(key: GoogleCredentials.secretKey, value: secret) }
                clientSecret = ""
            } catch {
                credentialsMessage = Self.secretNotSaved
            }
        }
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
        let outcome: DriveStatus
        do {
            let account = try await drive.connect()
            outcome = .connected(email: account.email)
        } catch {
            outcome = Self.driveRefusal(error).map(DriveStatus.error) ?? .disconnected
        }
        guard attempt == driveAttempt else { return }
        driveStatus = outcome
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
        do {
            try await drive.disconnect()
            driveStatus = .disconnected
        } catch {
            // Whatever happened, show where things stand; Disconnect stays
            // there to try again if the account is still kept.
            await refreshDrive()
        }
    }

    /// Saves the address, without spaces or a slash at its end, and connects
    /// to it with the typed token, which is forgotten once the server takes
    /// it. A token kept for the old address is forgotten first.
    func connectCloud() async {
        guard canConnectCloud else { return }
        let address = Self.address(serverURL)
        let typed = Self.trimmed(token)
        cloudAttempt += 1
        let attempt = cloudAttempt
        cloudStatus = .connecting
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
        }
        guard attempt == cloudAttempt else { return }
        cloudStatus = outcome
    }

    func disconnectCloud() async {
        guard case .connected = cloudStatus, !isCloudBusy else { return }
        cloudAttempt += 1
        isCloudBusy = true
        defer { isCloudBusy = false }
        do {
            try await cloud.disconnect()
            cloudStatus = .disconnected
        } catch {
            await refreshCloud()
        }
    }

    /// Empties the secret and token fields. The pane calls this when it goes
    /// away, so nothing typed stays in memory after the tab is left.
    func forgetTypedSecrets() {
        clientSecret = ""
        token = ""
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
        let storedSecret = await isSecretStored()
        guard attempt == driveAttempt else { return }
        hasStoredSecret = storedSecret
        guard configured else {
            driveStatus = .notConfigured
            return
        }
        guard ready else {
            driveStatus = .disconnected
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
            return
        }
        // As for Google: connected at once, the name when the server says it.
        let address = settings.cloudServerURL
        if case .connected = cloudStatus {} else { cloudStatus = .connected(name: "") }
        let instance = await cloud.instance()
        guard attempt == cloudAttempt, case .connected = cloudStatus else { return }
        cloudStatus = .connected(name: Self.name(of: instance, at: address))
    }

    /// Reads the Keychain off the main thread; only the answer leaves that thread.
    private func isSecretStored() async -> Bool {
        let secrets = self.secrets
        let stored = try? await BlockingCall.run {
            !Self.trimmed(secrets.get(key: GoogleCredentials.secretKey) ?? "").isEmpty
        }
        return stored ?? false
    }

    // MARK: Sentences for refusals

    /// Ours, chosen by case; nothing from the error's payload. nil for a
    /// sign-in that was cancelled, which needs no message.
    static func driveRefusal(_ error: Error) -> String? {
        switch error as? CloudError {
        case .Cancelled: nil
        case .TimedOut: "The sign-in took too long. Try again."
        case .AccessDenied: "Google did not give access."
        case .Network: "No connection."
        default: "Could not connect."
        }
    }

    /// Ours, chosen by case; nothing from the error's payload.
    static func cloudRefusal(_ error: Error) -> String {
        switch error as? CloudError {
        case .NotConfigured: "That address is not usable."
        case .AccessDenied: "The server refused this token."
        case .Network: "No connection."
        default: "Could not connect."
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
