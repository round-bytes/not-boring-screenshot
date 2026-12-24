import Foundation

/// Runs something on the main thread after a while. Passed in where tests
/// decide when the while is over.
enum Later {
    typealias Runner = (TimeInterval, @escaping () -> Void) -> Void

    static let onMain: Runner = { delay, run in
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { MainActor.assumeIsolated { run() } }
    }
}
