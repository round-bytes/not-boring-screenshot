import Foundation

/// The client of an upload service, built from the configuration last handed
/// over when it is first needed. Building it (which may read the Keychain)
/// and the short calls that must keep their order, such as starting and ending
/// a sign-in, run on one serial queue per service, never on the caller's
/// thread. Calls that can take long run elsewhere, through `BlockingCall`.
final class LazyClient<Configuration, Client: AnyObject>: @unchecked Sendable {
    /// What every service queue's label starts with.
    static var labelPrefix: String { "com.roundbytes.notboringscreenshot.cloud." }

    private enum State {
        case unbuilt(Configuration)
        /// nil when the configuration gives no client.
        case built(Client?)
    }

    private let queue: DispatchQueue
    private let build: (Configuration) -> Client?
    /// Read and written on `queue` only.
    private var state: State

    /// `build` runs on the queue, the first time a client is needed after each
    /// configuration is handed over.
    init(name: String, configuration: Configuration, build: @escaping (Configuration) -> Client?) {
        queue = DispatchQueue(label: Self.labelPrefix + name, qos: .userInitiated)
        self.build = build
        state = .unbuilt(configuration)
    }

    /// Hands over a new configuration and returns at once. On the queue, a
    /// client built from the old one is passed to `retire`; nothing is built.
    func reconfigure(_ configuration: Configuration, retire: @escaping (Client) -> Void = { _ in }) {
        queue.async {
            if case .built(let old?) = self.state { retire(old) }
            self.state = .unbuilt(configuration)
        }
    }

    /// The client, built first if needed; nil when the configuration gives none.
    func get() async -> Client? {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: self.current()) }
        }
    }

    /// Runs `work` on the queue with the client, built first if needed.
    func run<T>(_ work: @escaping (Client?) throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { continuation.resume(with: Result { try work(self.current()) }) }
        }
    }

    /// Runs `work` on the queue with the client if one is built. Builds nothing.
    func ifBuilt(_ work: @escaping (Client) -> Void) {
        queue.async {
            if case .built(let client?) = self.state { work(client) }
        }
    }

    /// Runs `work` on the queue, after everything already there.
    func enqueue(_ work: @escaping () -> Void) {
        queue.async(execute: work)
    }

    /// Returns once the work already on the queue has run. For tests, which
    /// wait on it.
    func settled() async {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume() }
        }
    }

    /// On the queue only.
    private func current() -> Client? {
        switch state {
        case .built(let client):
            return client
        case .unbuilt(let configuration):
            let client = build(configuration)
            state = .built(client)
            return client
        }
    }
}
