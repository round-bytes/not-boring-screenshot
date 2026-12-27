import AppKit
import os

/// The client secret of the Google app the Drive client signs in as: one
/// entered in Settings, kept in the Keychain, else the one a build supplies in
/// its Info.plist. Never a setting in `UserDefaults`.
enum GoogleCredentials {
    static let secretKey = "google.client_secret"
    /// The Info.plist key of the secret a build supplies.
    static let bundledSecretKey = "NBSGoogleClientSecret"

    /// Empty when there is none, which Google allows for some clients.
    static func clientSecret(secrets: SecretStore, bundle: Bundle = .main) -> String {
        if let stored = secrets.get(key: secretKey), !stored.isEmpty { return stored }
        return bundle.object(forInfoDictionaryKey: bundledSecretKey) as? String ?? ""
    }
}

/// Google Drive as an upload destination: connecting an account in the
/// browser, and uploads into the app's folder there. Every call into the core
/// that can reach the network goes through `BlockingCall`.
final class DriveService: UploadDestination {
    /// How long a sign-in waits for the browser to come back.
    static let signInTimeoutSeconds: UInt64 = 300

    let kind = UploadDestinationKind.googleDrive
    private let settings: AppSettings
    private let secrets: SecretStore
    private let endpoints: Endpoints
    private let openURL: (URL) -> Void
    /// nil while no client ID is set.
    private let client = OSAllocatedUnfairLock<DriveClient?>(initialState: nil)

    init(settings: AppSettings, secrets: SecretStore, endpoints: Endpoints = googleEndpoints(),
         openURL: @escaping (URL) -> Void = { NSWorkspace.shared.open($0) }) {
        self.settings = settings
        self.secrets = secrets
        self.endpoints = endpoints
        self.openURL = openURL
        reloadConfiguration()
    }

    /// A client ID is set.
    var isConfigured: Bool { current != nil }

    /// Configured, and an account is connected. Asks only the Keychain.
    var isReady: Bool { current?.isConnected() ?? false }

    private var current: DriveClient? { client.withLock { $0 } }

    /// Opens Google's sign-in page in the browser and waits, at most
    /// `signInTimeoutSeconds`, for it to come back. Starting again while a
    /// sign-in waits replaces that one.
    func connect() async throws -> Account {
        guard let client = current else { throw CloudError.NotConfigured }
        let address = try await BlockingCall.run { try client.beginSignIn() }
        guard let url = URL(string: address) else {
            // The address is built from the configured endpoints.
            Self.inBackground { client.cancelSignIn() }
            throw CloudError.NotConfigured
        }
        let openURL = openURL
        await MainActor.run { openURL(url) }
        return try await BlockingCall.run { try client.finishSignIn(timeoutSecs: Self.signInTimeoutSeconds) }
    }

    /// Ends a sign-in that waits for the browser; `connect` then throws
    /// `CloudError.Cancelled`. Does nothing when none waits.
    func cancelConnect() {
        guard let client = current else { return }
        Self.inBackground { client.cancelSignIn() }
    }

    /// Forgets the account here at once, then revokes it at Google.
    func disconnect() async throws {
        guard let client = current else { throw CloudError.NotConfigured }
        try await BlockingCall.run { try client.signOut() }
    }

    /// nil when not connected or on any failure.
    func account() async -> Account? {
        guard let client = current else { return nil }
        return try? await BlockingCall.run { try client.account() }
    }

    /// Builds the client again from the current client ID and secret. A
    /// sign-in begun with the old ones is ended.
    func reloadConfiguration() {
        let config = DriveConfig(clientId: settings.googleClientID, clientSecret: GoogleCredentials.clientSecret(secrets: secrets),
                                 endpoints: endpoints)
        let fresh = try? DriveClient(config: config, store: secrets)
        let old = client.withLock { slot in
            defer { slot = fresh }
            return slot
        }
        if let old { Self.inBackground { old.cancelSignIn() } }
    }

    func upload(_ file: UploadFile, makePublic: Bool, progress: @escaping @Sendable (Double) -> Void,
                cancel: CancelToken) async throws -> UploadedFile {
        guard let client = current else { throw CloudError.NotConfigured }
        let request = UploadRequest(file, makePublic: makePublic)
        let fraction = UploadFraction(progress)
        let result = try await BlockingCall.run { try client.upload(request: request, progress: fraction, cancel: cancel) }
        return UploadedFile(result)
    }

    /// For calls into the core that return at once but are still kept off
    /// the main thread.
    private static func inBackground(_ work: @escaping @Sendable () -> Void) {
        DispatchQueue.global(qos: .userInitiated).async(execute: work)
    }
}
