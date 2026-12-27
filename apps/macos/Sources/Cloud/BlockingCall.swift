import Foundation

/// Runs a blocking call into the core, such as a network request, without
/// holding up the caller: on a thread of its own, never on the main thread or
/// a thread of Swift's cooperative pool, which must not block. A thread per
/// call, since a sign-in or an upload can block for minutes and a shared pool
/// of threads would run out.
enum BlockingCall {
    static let threadName = "BlockingCall"

    /// A cancelled task does not end `work`: the answer is whatever `work`
    /// returns or throws.
    static func run<T>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            let thread = Thread {
                continuation.resume(with: Result { try work() })
            }
            thread.name = threadName
            thread.qualityOfService = .userInitiated
            thread.start()
        }
    }

    /// Like `run`, for a call the core ends when `cancel` is raised: cancelling
    /// the task raises it. A task that is already cancelled does not start the
    /// call. The token is raised from another thread, so whoever cancels never
    /// calls into the core.
    static func run<T>(raising cancel: CancelToken, _ work: @escaping @Sendable () throws -> T) async throws -> T {
        try await withTaskCancellationHandler {
            if Task.isCancelled {
                raise(cancel)
                throw CloudError.Cancelled
            }
            return try await run(work)
        } onCancel: {
            raise(cancel)
        }
    }

    private static func raise(_ cancel: CancelToken) {
        DispatchQueue.global(qos: .userInitiated).async { cancel.cancel() }
    }
}
