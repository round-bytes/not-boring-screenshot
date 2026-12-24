import Foundation

/// Why macOS does not let the app do something.
enum PermissionRefusal {
    /// macOS does not allow it.
    case refused
    /// macOS was never asked. That happens only when what needs it is turned
    /// on.
    case notAsked
    /// macOS is asking, and has not had an answer yet.
    case asking
}

/// A permission the user gives in System Settings, where nobody tells the app
/// about it.
protocol SettingsPermission: AnyObject {
    var isGranted: Bool { get }
    /// The user was never asked.
    var isUndecided: Bool { get }
    /// Brings up the system's question and returns at once, with the
    /// question still on the screen; true when it is granted already.
    func request() -> Bool
}

/// Asks for such a permission, at most once while the app runs.
@MainActor
final class SettingsAccess {
    private let permission: SettingsPermission
    private var hasAsked = false

    init(_ permission: SettingsPermission) {
        self.permission = permission
    }

    /// Whether `ask` brings up the system's question.
    var needsToAsk: Bool { !hasAsked && !permission.isGranted && permission.isUndecided }

    /// nil when it is allowed.
    var refusal: PermissionRefusal? { permission.isGranted ? nil : needsToAsk ? .notAsked : .refused }

    /// Brings up the system's question, unless it had its answer, and returns
    /// what came of it.
    func ask() -> PermissionRefusal? {
        guard needsToAsk else { return refusal }
        hasAsked = true
        return permission.request() ? refusal : .asking
    }
}
