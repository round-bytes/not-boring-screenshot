import AppKit
import IOKit.hid

/// The keyboard, through an event tap that only listens. What is typed into
/// a password field never gets here: macOS keeps it from every tap.
final class SystemKeys: KeyListening {
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var onKey: ((KeyPress) -> Void)?

    var isGranted: Bool { access == kIOHIDAccessTypeGranted }
    var isUndecided: Bool { access == kIOHIDAccessTypeUnknown }

    private var access: IOHIDAccessType {
        SystemDevices.notInTests()
        return IOHIDCheckAccess(kIOHIDRequestTypeListenEvent)
    }

    func request() -> Bool {
        SystemDevices.notInTests()
        return IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)
    }

    func start(_ onKey: @escaping (KeyPress) -> Void) -> Bool {
        stop()
        // Making a tap without it would bring the system's question up.
        guard isGranted, let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .listenOnly, eventsOfInterest: 1 << CGEventType.keyDown.rawValue,
            callback: { _, type, event, keys in
                if let keys { Unmanaged<SystemKeys>.fromOpaque(keys).takeUnretainedValue().heard(type, event) }
                return Unmanaged.passUnretained(event)
            }, userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return false }
        self.onKey = onKey
        self.tap = tap
        source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        // Reading a key's character is the main thread's to do.
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        return true
    }

    func stop() {
        if let tap { CFMachPortInvalidate(tap) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        (tap, source, onKey) = (nil, nil, nil)
    }

    deinit { stop() }

    private func heard(_ type: CGEventType, _ event: CGEvent) {
        switch type {
        case .keyDown:
            guard let key = NSEvent(cgEvent: event) else { return }
            onKey?(KeyPress(keyCode: key.keyCode, characters: key.characters(byApplyingModifiers: []),
                            modifiers: key.modifierFlags.intersection(.deviceIndependentFlagsMask)))
        // macOS switches a tap off that was slow to answer once.
        case .tapDisabledByTimeout, .tapDisabledByUserInput: if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
        default: break
        }
    }
}

/// The mouse in every app. Seeing clicks needs nobody's permission.
final class SystemClicks: ClickListening {
    private static let buttons: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
    private var monitors: [Any] = []

    func start(_ onClick: @escaping (CGPoint) -> Void) {
        SystemDevices.notInTests()
        stop()
        let elsewhere = NSEvent.addGlobalMonitorForEvents(matching: Self.buttons) { onClick($0.locationInWindow) }
        // This app's own windows: only those the recording shows.
        let here = NSEvent.addLocalMonitorForEvents(matching: Self.buttons) { event in
            MainActor.assumeIsolated {
                if let window = event.window, CaptureVisibility.appearsInCaptures(window) { onClick(window.convertPoint(toScreen: event.locationInWindow)) }
            }
            return event
        }
        monitors = [elsewhere, here].compactMap { $0 }
    }

    func stop() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
    }

    deinit { stop() }
}
