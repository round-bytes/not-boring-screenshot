import AppKit
import SwiftUI
import os

/// Hosts the welcome guide. Opened at first run, from the status menu
/// (Welcome Guide…), from Settings › About, and whenever a capture is
/// attempted without the permission.
@MainActor
final class OnboardingWindowController: NSWindowController, NSWindowDelegate {
    private let model: OnboardingModel
    private let onOpen: () -> Void
    private let onClose: () -> Void

    init(model: OnboardingModel, onOpen: @escaping () -> Void, onClose: @escaping () -> Void,
         relaunch: (() -> Void)? = nil, openKeyboardSettings: (() -> Void)? = nil,
         setUpCloud: @escaping (UploadDestinationKind) -> Void = { _ in }) {
        self.model = model
        self.onOpen = onOpen
        self.onClose = onClose
        let window = GuideWindow(contentRect: CGRect(origin: .zero, size: OnboardingView.size),
                                 styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
                                 backing: .buffered, defer: true)
        // The title is for the Window menu and VoiceOver; the screens have their own.
        window.title = String(localized: .onboardingWindowTitle)
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self
        window.onCancel = { [weak self] in self?.close() }

        let host = NSHostingView(rootView: OnboardingView(
            model: model,
            actions: OnboardingActions(relaunch: relaunch ?? { OnboardingWindowController.relaunch() },
                                       openKeyboardSettings: openKeyboardSettings
                                           ?? { SystemSettingsLinks.open(SystemSettingsLinks.keyboardShortcuts, fallback: SystemSettingsLinks.keyboard) },
                                       setUpCloud: setUpCloud,
                                       learnAboutCloud: { NSWorkspace.shared.open(AppEnvironment.repositoryURL) },
                                       close: { [weak self] in self?.close() })
        ))
        // The window keeps one size, and its content reaches under the buttons:
        // no room is added for a title bar.
        host.sizingOptions = []
        host.safeAreaRegions = []
        window.contentView = host
        window.setContentSize(OnboardingView.size)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func show() {
        guard let window else { return }
        model.refresh()
        model.startPolling()
        if !isOpen {
            isOpen = true
            onOpen()
            window.center()
        }
        ScreenPresence.show(self)
        ScreenPresence.activateApp()
        Logger(subsystem: "com.roundbytes.notboringscreenshot", category: "permissions")
            .notice("welcome guide shown at \(self.model.step.rawValue, privacy: .public)")
    }

    /// Between `show()` and the window closing (`isVisible` stays false
    /// under the test runner).
    private(set) var isOpen = false

    func windowWillClose(_ notification: Notification) {
        isOpen = false
        model.stopPolling()
        // Progress is kept; only closing on the last step counts as finished.
        model.windowClosed()
        onClose()
    }

    /// Starts a new instance of the app and quits this one. macOS applies a
    /// newly granted Screen Recording permission to a fresh process.
    static func relaunch() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        process.arguments = ["-n", Bundle.main.bundlePath]
        do {
            try process.run()
        } catch {
            NSSound.beep()
            return
        }
        NSApp.terminate(nil)
    }
}

/// The guide's window. Esc closes it.
final class GuideWindow: NSWindow {
    /// Esc (cancelOperation) when nothing inside the window took it.
    var onCancel: (() -> Void)?

    override func cancelOperation(_ sender: Any?) {
        if let onCancel { onCancel() } else { super.cancelOperation(sender) }
    }
}
