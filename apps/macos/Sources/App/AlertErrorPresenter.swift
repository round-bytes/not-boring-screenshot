import AppKit

/// Shows capture errors in a standard alert.
@MainActor
final class AlertErrorPresenter: ErrorPresenting {
    func show(_ message: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(localized: .alertCaptureFailed)
        alert.informativeText = message
        alert.addButton(withTitle: String(localized: .commonOk))
        ScreenPresence.runModal(alert)
    }
}
