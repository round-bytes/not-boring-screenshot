import Foundation
import os

/// Not Boring Cloud as an upload destination: the server a person hosts
/// themselves, reached with a token made on it. Every call into the core that
/// can reach the network goes through `BlockingCall`.
final class CloudService: UploadDestination {
    let kind = UploadDestinationKind.notBoringCloud
    private let settings: AppSettings
    private let secrets: SecretStore
    /// nil while the address is not one the core accepts.
    private let client = OSAllocatedUnfairLock<CloudClient?>(initialState: nil)

    init(settings: AppSettings, secrets: SecretStore) {
        self.settings = settings
        self.secrets = secrets
        reloadConfiguration()
    }

    /// The address is one the core accepts: `https://`, or `http://` on this
    /// Mac, with nothing after the host and port.
    var isConfigured: Bool { current != nil }

    /// Configured, and a token is stored for this address. Asks only the
    /// Keychain.
    var isReady: Bool { current?.isConnected() ?? false }

    private var current: CloudClient? { client.withLock { $0 } }

    /// Checks `token` with the server and keeps it only if the server takes it.
    func connect(token: String) async throws -> Instance {
        guard let client = current else { throw CloudError.NotConfigured }
        return try await BlockingCall.run { try client.connect(token: token) }
    }

    /// Forgets the token.
    func disconnect() async throws {
        guard let client = current else { throw CloudError.NotConfigured }
        try await BlockingCall.run { try client.disconnect() }
    }

    /// What the server says about itself; nil when not connected or on any
    /// failure.
    func instance() async -> Instance? {
        guard let client = current else { return nil }
        return try? await BlockingCall.run { try client.instance() }
    }

    /// Builds the client again from the current address.
    func reloadConfiguration() {
        let fresh = try? CloudClient(config: CloudConfig(baseUrl: settings.cloudServerURL), store: secrets)
        client.withLock { $0 = fresh }
    }

    func upload(_ file: UploadFile, makePublic: Bool, progress: @escaping @Sendable (Double) -> Void,
                cancel: CancelToken) async throws -> UploadedFile {
        guard let client = current else { throw CloudError.NotConfigured }
        let request = UploadRequest(file, makePublic: makePublic)
        let fraction = UploadFraction(progress)
        let result = try await BlockingCall.run { try client.upload(request: request, progress: fraction, cancel: cancel) }
        return UploadedFile(result)
    }
}
