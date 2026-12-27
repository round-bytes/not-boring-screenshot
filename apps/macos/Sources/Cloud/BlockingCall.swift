import Foundation

/// Runs a blocking call into the core, such as a network request, without
/// holding up the caller: on a global dispatch queue, never on the main thread
/// or a thread of Swift's cooperative pool, which must not block.
enum BlockingCall {
    static func run<T>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(with: Result { try work() })
            }
        }
    }
}
