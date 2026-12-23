import AppKit

/// Shows capture errors in a standard alert.
@MainActor
final class AlertErrorPresenter: ErrorPresenting {
    func show(_ message: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Capture failed"
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        ScreenPresence.runModal(alert)
    }
}
