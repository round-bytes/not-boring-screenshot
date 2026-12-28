import Foundation

/// Not Boring Cloud as an upload destination: the server a person hosts
/// themselves, reached with a token made on it.
///
/// No member waits on the caller's thread. The client is built when first
/// needed, on the service's own queue; calls that read the Keychain or can
/// take long run through `BlockingCall`.
final class CloudService: UploadDestination {
    let kind = UploadDestinationKind.notBoringCloud
    private let settings: AppSettings
    /// Built from the address; none while the address is not one the core accepts.
    private let client: LazyClient<String, CloudClient>
    private let secrets: SecretStore
    /// Where the password of new links is kept, in the Keychain.
    static let linkPasswordKey = "notboring.link_password"

    /// Call on the main thread. Copies the address out of `settings` and
    /// returns: nothing is read from the Keychain and no client is built here.
    @MainActor
    init(settings: AppSettings, secrets: SecretStore) {
        self.settings = settings
        self.secrets = secrets
        client = LazyClient(name: "notboring", configuration: settings.cloudServerURL) { address in
            try? CloudClient(config: CloudConfig(baseUrl: address), store: secrets)
        }
    }

    /// The address is one the core accepts: `https://`, or `http://` on this
    /// Mac, with nothing after the host and port.
    func isConfigured() async -> Bool {
        await client.get() != nil
    }

    /// Configured, and a token is stored for this address. False too when the
    /// Keychain cannot be read.
    func isReady() async -> Bool {
        guard let client = await client.get() else { return false }
        return (try? await BlockingCall.run { client.isConnected() }) ?? false
    }

    /// Checks `token` with the server and keeps it only if the server takes it.
    func connect(token: String) async throws -> Instance {
        guard let client = await client.get() else { throw CloudError.NotConfigured }
        return try await BlockingCall.run { try client.connect(token: token) }
    }

    /// Forgets the token.
    func disconnect() async throws {
        guard let client = await client.get() else { throw CloudError.NotConfigured }
        try await BlockingCall.run { try client.disconnect() }
    }

    /// What the server says about itself; nil when not connected or on any
    /// failure.
    func instance() async -> Instance? {
        guard let client = await client.get() else { return nil }
        return try? await BlockingCall.run { try client.instance() }
    }

    /// Call on the main thread when the address changed. Copies it and
    /// returns; the client is built again when next needed.
    @MainActor
    func reloadConfiguration() {
        client.reconfigure(settings.cloudServerURL)
    }

    func upload(_ file: UploadFile, makePublic: Bool, progress: @escaping @Sendable (Double) -> Void,
                cancel: CancelToken) async throws -> UploadedFile {
        guard let client = await client.get() else { throw CloudError.NotConfigured }
        let request = UploadRequest(file, makePublic: makePublic)
        let fraction = UploadFraction(progress)
        let (expiry, protected) = await MainActor.run { (settings.cloudLinkExpiry.seconds, settings.cloudLinkHasPassword) }
        let secrets = secrets
        let result = try await BlockingCall.run(raising: cancel) {
            let password = protected ? secrets.get(key: Self.linkPasswordKey) : nil
            if protected, password == nil {
                throw CloudError.Store("link_password")
            }
            let options = LinkOptions(expiresIn: expiry, password: password)
            return try client.upload(request: request, options: options, progress: fraction, cancel: cancel)
        }
        return UploadedFile(result)
    }

    /// Returns once the work already on the service's queue has run. For
    /// tests, which wait on it.
    func settled() async {
        await client.settled()
    }
}
