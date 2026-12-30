import AppKit
import os

/// The client secret of the Google app the Drive client signs in as: one
/// entered in Settings, kept in the Keychain, else the one a build supplies in
/// its Info.plist. Never a setting in `UserDefaults`.
enum GoogleCredentials {
    static let secretKey = "google.client_secret"
    /// The Info.plist key of the secret a build supplies.
    static let bundledSecretKey = "NBSGoogleClientSecret"

    /// Whether `clientID` is the build's own and the build has its secret too:
    /// then signing in needs nothing from the person.
    static func isBuiltIn(_ clientID: String, bundle: Bundle = .main) -> Bool {
        !clientID.isEmpty && clientID == bundled(AppSettings.bundledGoogleClientIDKey, in: bundle)
            && !bundled(bundledSecretKey, in: bundle).isEmpty
    }

    /// The secret that goes with `clientID`, without surrounding spaces. A
    /// built-in client always uses the build's: a secret typed for another
    /// client would be refused. Empty when there is none, which Google allows
    /// for some clients. Reads the Keychain, so never call it on the main
    /// thread.
    static func clientSecret(for clientID: String = "", secrets: SecretStore, bundle: Bundle = .main) -> String {
        if isBuiltIn(clientID, bundle: bundle) { return bundled(bundledSecretKey, in: bundle) }
        let stored = secrets.get(key: secretKey)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !stored.isEmpty { return stored }
        return bundled(bundledSecretKey, in: bundle)
    }

    private static func bundled(_ key: String, in bundle: Bundle) -> String {
        (bundle.object(forInfoDictionaryKey: key) as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// Printing, logging or dumping a configuration never shows the client secret.
extension DriveConfig: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    public var description: String {
        "DriveConfig(clientId: \(clientId), clientSecret: <redacted>, endpoints: \(endpoints))"
    }

    public var debugDescription: String { description }

    public var customMirror: Mirror {
        Mirror(self, children: ["clientId": clientId, "clientSecret": "<redacted>", "endpoints": endpoints],
               displayStyle: .struct)
    }
}

/// Google Drive as an upload destination: connecting an account in the
/// browser, and uploads into the app's folder there.
///
/// No member waits on the caller's thread. The client is built when first
/// needed, on the service's own queue, since that reads the client secret
/// from the Keychain; calls that can take long run through `BlockingCall`.
final class DriveService: UploadDestination {
    /// How long a sign-in waits for the browser to come back.
    static let signInTimeoutSeconds: UInt64 = 300

    /// Google's own name for it, the same in every language.
    static let name = "Google Drive"
    private let settings: AppSettings
    private let openURL: @MainActor (URL) -> Bool
    /// Built from the client ID; none while no client ID is set.
    private let client: LazyClient<String, DriveClient>

    /// Call on the main thread. Copies the client ID out of `settings` and
    /// returns: nothing is read from the Keychain, nothing is asked of the
    /// core and no client is built here. Without `endpoints`, Google's are
    /// asked of the core when the client is built, on the service's queue.
    /// `openURL` sends the browser to the sign-in page and says whether it did.
    @MainActor
    init(settings: AppSettings, secrets: SecretStore, endpoints: Endpoints? = nil, bundle: Bundle = .main,
         openURL: @escaping @MainActor (URL) -> Bool = { NSWorkspace.shared.open($0) }) {
        self.settings = settings
        self.openURL = openURL
        client = LazyClient(name: "drive", configuration: settings.googleClientID) { clientID in
            guard !clientID.isEmpty else { return nil }
            let config = DriveConfig(clientId: clientID, clientSecret: GoogleCredentials.clientSecret(for: clientID, secrets: secrets, bundle: bundle),
                                     endpoints: endpoints ?? googleEndpoints())
            return try? DriveClient(config: config, store: secrets)
        }
    }

    /// A client ID is set.
    func isConfigured() async -> Bool {
        await client.get() != nil
    }

    /// Configured, and a sign-in for this client ID is stored. False too when
    /// the Keychain cannot be read.
    func isReady() async -> Bool {
        guard let client = await client.get() else { return false }
        return (try? await BlockingCall.run { client.isConnected() }) ?? false
    }

    /// Opens Google's sign-in page in the browser and waits, at most
    /// `signInTimeoutSeconds`, for it to come back. Starting again while a
    /// sign-in waits replaces that one; cancelling the task ends it.
    func connect() async throws -> Account {
        let lazy = client
        let begun = OSAllocatedUnfairLock<DriveClient?>(initialState: nil)
        // On the queue, so it comes after a sign-in that is still being begun.
        let end: @Sendable () -> Void = {
            lazy.enqueue { begun.withLock { $0 }?.cancelSignIn() }
        }
        return try await withTaskCancellationHandler {
            let (client, address) = try await lazy.run { client -> (DriveClient, String) in
                guard let client else { throw CloudError.NotConfigured }
                let address = try client.beginSignIn()
                begun.withLock { $0 = client }
                return (client, address)
            }
            if Task.isCancelled {
                end()
                throw CloudError.Cancelled
            }
            guard let url = Self.browserURL(address) else {
                end()
                throw CloudError.NotConfigured
            }
            guard await openURL(url) else {
                end()
                throw CloudError.Io(String(localized: .cloudBrowserNotOpened))
            }
            return try await BlockingCall.run { try client.finishSignIn(timeoutSecs: Self.signInTimeoutSeconds) }
        } onCancel: {
            end()
        }
    }

    /// Ends a sign-in that waits for the browser; `connect` then throws
    /// `CloudError.Cancelled`. Does nothing when none waits.
    func cancelConnect() {
        client.ifBuilt { $0.cancelSignIn() }
    }

    /// Forgets the account here at once, then revokes it at Google.
    func disconnect() async throws {
        guard let client = await client.get() else { throw CloudError.NotConfigured }
        try await BlockingCall.run { try client.signOut() }
    }

    /// nil when not connected or on any failure.
    func account() async -> Account? {
        guard let client = await client.get() else { return nil }
        return try? await BlockingCall.run { try client.account() }
    }

    /// Call on the main thread when the client ID or secret changed. Copies
    /// the client ID and returns; the client is built again when next needed.
    /// A sign-in begun with the old client ends.
    @MainActor
    func reloadConfiguration() {
        client.reconfigure(settings.googleClientID) { $0.cancelSignIn() }
    }

    func upload(_ file: UploadFile, makePublic: Bool, progress: @escaping @Sendable (Double) -> Void,
                cancel: CancelToken) async throws -> UploadedFile {
        guard let client = await client.get() else { throw CloudError.NotConfigured }
        let request = UploadRequest(file, makePublic: makePublic)
        let fraction = UploadFraction(progress, link: file.onLink)
        let result = try await BlockingCall.run(raising: cancel) {
            try client.upload(request: request, progress: fraction, cancel: cancel)
        }
        return UploadedFile(result)
    }

    /// Returns once the work already on the service's queue has run. For
    /// tests, which wait on it.
    func settled() async {
        await client.settled()
    }

    /// The sign-in address, only when the browser may be sent there: `https`,
    /// or `http` on this Mac.
    private static func browserURL(_ address: String) -> URL? {
        guard let url = URL(string: address), let scheme = url.scheme?.lowercased(),
              let host = url.host(percentEncoded: false)?.lowercased(), !host.isEmpty else { return nil }
        switch scheme {
        case "https": return url
        case "http": return host == "127.0.0.1" || host == "localhost" ? url : nil
        default: return nil
        }
    }
}
