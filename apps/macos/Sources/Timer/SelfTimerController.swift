import AppKit

/// A clock's beat.
@MainActor
protocol Ticking: AnyObject {
    /// Calls `tick` again and again, at an even pace, until `stop`.
    func start(_ tick: @escaping @MainActor () -> Void)
    func stop()
}

final class SecondTicker: Ticking {
    private let interval: TimeInterval
    private var timer: Timer?

    init(every interval: TimeInterval = 1) {
        self.interval = interval
    }

    func start(_ tick: @escaping @MainActor () -> Void) {
        stop()
        let timer = Timer(timeInterval: interval, repeats: true) { _ in MainActor.assumeIsolated { tick() } }
        // Common modes: an open menu does not hold the countdown up.
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }
}

/// The countdown before a timed capture.
@MainActor
protocol CountingDown: AnyObject {
    /// Counts `seconds` down over `area` (global points) and returns where
    /// the area is when the time is up, with nothing of the countdown left
    /// on screen; nil when it was cancelled or its display changed.
    func countDown(_ seconds: Int, area: CGRect, displayID: CGDirectDisplayID, screenFrame: CGRect) async
        -> (area: CGRect, screenFrame: CGRect)?
    /// Ends a countdown as Esc does.
    func cancel()
}

/// Shows the seconds left at the top of the screen, which is dimmed but for
/// the area. All of it can be used meanwhile.
@MainActor
final class SelfTimerController: CountingDown {
    let countdown: CountdownPanel
    private(set) lazy var dim = DimPanel(screenFrame: screenFrame)
    private(set) var showsPanels = false

    private let ticker: Ticking
    private let cancelKey: CancelKeyRegistering
    private let displays: DisplayIdentifying
    /// Waits until a frame without the panels has been on screen.
    private let settle: () async -> Void
    private var remaining = 0
    private var area = CGRect.zero, screenFrame = CGRect.zero
    private var displayID: CGDirectDisplayID = 0
    private var continuation: CheckedContinuation<Bool, Never>?
    private var screenObserver: NSObjectProtocol?

    /// `name` is what the countdown is to, for VoiceOver.
    init(name: String = String(localized: .menuSelfTimer), ticker: Ticking? = nil, cancelKey: CancelKeyRegistering = EscapeHotKey(),
         displays: DisplayIdentifying = SystemDisplays(),
         settle: @escaping () async -> Void = { try? await Task.sleep(for: .milliseconds(50)) }) {
        countdown = CountdownPanel(name: name)
        self.ticker = ticker ?? SecondTicker()
        self.cancelKey = cancelKey
        self.displays = displays
        self.settle = settle
        countdown.onClick = { [weak self] in self?.finish(false) }
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.screensChanged() }
        }
    }

    deinit {
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
    }

    func countDown(_ seconds: Int, area: CGRect, displayID: CGDirectDisplayID, screenFrame: CGRect) async
        -> (area: CGRect, screenFrame: CGRect)? {
        finish(false)                                            // never two at once
        remaining = seconds
        self.area = area
        self.displayID = displayID
        self.screenFrame = screenFrame
        countdown.text = "\(seconds)"
        place()
        showsPanels = true
        ScreenPresence.orderFront(dim)
        ScreenPresence.orderFront(countdown)
        // Esc cancels whichever app is being used meanwhile.
        cancelKey.enable { [weak self] in
            MainActor.assumeIsolated { self?.finish(false) }
        }
        ticker.start { [weak self] in self?.tick() }
        guard await withCheckedContinuation({ continuation = $0 }) else { return nil }
        await settle()
        return (self.area, self.screenFrame)
    }

    func cancel() { finish(false) }

    private func tick() {
        remaining -= 1
        if remaining > 0 {
            countdown.text = "\(remaining)"
            place()
        } else {
            finish(true)
        }
    }

    /// Ends the countdown once: everything it held is given back first.
    private func finish(_ timeIsUp: Bool) {
        ticker.stop()
        guard let continuation else { return }
        self.continuation = nil
        cancelKey.disable()
        showsPanels = false
        countdown.orderOut(nil)
        dim.orderOut(nil)
        continuation.resume(returning: timeIsUp)
    }

    /// The display went away or changed size: the area is no longer what was
    /// chosen, so nothing is captured. One that only moved in the
    /// arrangement keeps counting.
    func screensChanged() {
        guard continuation != nil else { return }
        guard let frame = displays.frame(for: displayID), frame.size == screenFrame.size else { return finish(false) }
        area = area.offsetBy(dx: frame.minX - screenFrame.minX, dy: frame.minY - screenFrame.minY)
        screenFrame = frame
        place()
    }

    private func place() {
        countdown.place(CountdownPanel.frame(size: countdown.size, screen: screenFrame))
        dim.place(screenFrame)
        dim.hole = area
    }
}
