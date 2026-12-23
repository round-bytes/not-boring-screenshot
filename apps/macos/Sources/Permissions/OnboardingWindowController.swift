import AppKit
import Combine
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
    private var observers: [AnyCancellable] = []

    init(model: OnboardingModel, onOpen: @escaping () -> Void, onClose: @escaping () -> Void,
         relaunch: (() -> Void)? = nil, openKeyboardSettings: (() -> Void)? = nil) {
        self.model = model
        self.onOpen = onOpen
        self.onClose = onClose
        let hosting = NSHostingController(rootView: AnyView(EmptyView()))
        hosting.sizingOptions = [.preferredContentSize]
        let window = TopAnchoredWindow(contentViewController: hosting)
        window.styleMask = [.titled, .closable]
        window.title = "Welcome to Not Boring Screenshot"
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self
        window.onCancel = { [weak self] in self?.close() }

        hosting.rootView = AnyView(OnboardingView(
            model: model,
            actions: OnboardingActions(relaunch: relaunch ?? { OnboardingWindowController.relaunch() },
                                       openKeyboardSettings: openKeyboardSettings
                                           ?? { SystemSettingsLinks.open(SystemSettingsLinks.keyboardShortcuts, fallback: SystemSettingsLinks.keyboard) },
                                       close: { [weak self] in self?.close() })
        ))
        window.setContentSize(hosting.view.fittingSize)

        // Try it: step aside to a corner so the screen is free to capture;
        // come back to where the window was afterwards. Other steps keep the
        // window where it is (its top-left corner stays put as the height
        // changes).
        model.$step
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] step in MainActor.assumeIsolated { self?.stepChanged(to: step) } }
            .store(in: &observers)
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
            placeOnOpening()
        }
        ScreenPresence.show(self)
        ScreenPresence.activateApp()
        Logger(subsystem: "com.roundbytes.notboringscreenshot", category: "permissions")
            .notice("welcome guide shown at \(self.model.step.rawValue, privacy: .public)")
    }

    /// Between `show()` and the window closing (`isVisible` stays false
    /// under the test runner).
    private(set) var isOpen = false

    /// Where the window's top-left corner was before Try it moved it.
    private var topLeftBeforeTryIt: CGPoint?
    /// The step the window was last placed for.
    private var placedStep: OnboardingStep?

    /// Opening: centred, or in the corner when it opens at Try it.
    private func placeOnOpening() {
        guard let window else { return }
        window.center()
        topLeftBeforeTryIt = nil
        placedStep = nil
        stepChanged(to: model.step)
    }

    private func stepChanged(to step: OnboardingStep) {
        guard let window, let screen = window.screen ?? NSScreen.main else { return }
        let move = Self.placement(from: placedStep, to: step, frame: window.frame,
                                  visibleFrame: screen.visibleFrame, savedTopLeft: topLeftBeforeTryIt)
        placedStep = step
        topLeftBeforeTryIt = move.savedTopLeft
        if let origin = move.origin, origin != window.frame.origin {
            window.setFrameOrigin(origin)
        }
    }

    /// What a step change does to the window: Try it saves the top-left
    /// corner and moves to the screen's corner; leaving Try it puts the
    /// window back (kept on screen); any other change leaves it alone.
    /// `origin` is nil when the window stays where it is.
    static func placement(from old: OnboardingStep?, to new: OnboardingStep, frame: CGRect, visibleFrame: CGRect,
                          savedTopLeft: CGPoint?) -> (origin: CGPoint?, savedTopLeft: CGPoint?) {
        if new == .tryIt {
            guard old != .tryIt else { return (nil, savedTopLeft) }
            let topLeft = CGPoint(x: frame.minX, y: frame.maxY)
            return (cornerOrigin(windowSize: frame.size, visibleFrame: visibleFrame), topLeft)
        }
        if old == .tryIt, let saved = savedTopLeft {
            return (returnOrigin(topLeft: saved, size: frame.size, visibleFrame: visibleFrame), nil)
        }
        return (nil, savedTopLeft)
    }

    /// The window's origin in the top-right corner of `visibleFrame`, inset
    /// by a margin, for the Try it step.
    static func cornerOrigin(windowSize: CGSize, visibleFrame: CGRect, margin: CGFloat = 20) -> CGPoint {
        CGPoint(x: visibleFrame.maxX - windowSize.width - margin, y: visibleFrame.maxY - windowSize.height - margin)
    }

    /// The origin that puts the window's top-left corner back at `topLeft`
    /// at its current size, moved just enough to stay inside `visibleFrame`.
    static func returnOrigin(topLeft: CGPoint, size: CGSize, visibleFrame: CGRect) -> CGPoint {
        let x = min(max(topLeft.x, visibleFrame.minX), max(visibleFrame.minX, visibleFrame.maxX - size.width))
        let top = min(max(topLeft.y, visibleFrame.minY + size.height), visibleFrame.maxY)
        return CGPoint(x: x, y: top - size.height)
    }

    func windowWillClose(_ notification: Notification) {
        isOpen = false
        model.stopPolling()
        // Progress is kept; only closing on the last step counts as done.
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

/// A window that grows and shrinks from its bottom edge: a change of size
/// alone (the guide's content got taller or shorter) keeps the top-left
/// corner where it is, instead of AppKit's fixed bottom-left corner. Esc
/// closes it.
final class TopAnchoredWindow: NSWindow {
    /// Esc (cancelOperation) when nothing inside the window took it.
    var onCancel: (() -> Void)?

    override func cancelOperation(_ sender: Any?) {
        if let onCancel { onCancel() } else { super.cancelOperation(sender) }
    }

    override func setFrame(_ frameRect: NSRect, display flag: Bool) {
        super.setFrame(anchored(frameRect), display: flag)
    }

    override func setFrame(_ frameRect: NSRect, display displayFlag: Bool, animate animateFlag: Bool) {
        super.setFrame(anchored(frameRect), display: displayFlag, animate: animateFlag)
    }

    private func anchored(_ requested: NSRect) -> NSRect {
        Self.keepingTopLeft(current: frame, requested: requested)
    }

    /// A request that changes the size but keeps the origin is a resize in
    /// place: it is moved so the top edge stays put. A request that moves
    /// the window is followed as given.
    static func keepingTopLeft(current: CGRect, requested: CGRect) -> CGRect {
        guard requested.origin == current.origin, requested.size != current.size,
              current.width > 0, current.height > 0 else { return requested }
        var result = requested
        result.origin.y = current.maxY - requested.height
        return result
    }
}
