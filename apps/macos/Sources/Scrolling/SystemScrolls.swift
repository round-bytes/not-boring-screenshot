import ApplicationServices
import IOKit.hid

/// Scrolls what is under the pointer, as a trackpad does. macOS has to let
/// this app send events ("Accessibility").
protocol ScrollSending: SettingsPermission {
    /// `points` down or to the right; up or to the left when negative.
    func scroll(by points: Int, along axis: Axis)
}

final class SystemScrolls: ScrollSending {
    var isGranted: Bool {
        SystemDevices.notInTests()
        // The second knows at once what was allowed while the app runs.
        return CGPreflightPostEventAccess() || AXIsProcessTrusted()
    }

    var isUndecided: Bool {
        SystemDevices.notInTests()
        return IOHIDCheckAccess(kIOHIDRequestTypePostEvent) == kIOHIDAccessTypeUnknown
    }

    func request() -> Bool {
        SystemDevices.notInTests()
        return CGRequestPostEventAccess()
    }

    func scroll(by points: Int, along axis: Axis) {
        SystemDevices.notInTests()
        Self.event(points: points, axis: axis)?.post(tap: .cghidEventTap)
    }

    /// Where the pointer is.
    static func event(points: Int, axis: Axis) -> CGEvent? {
        // Content goes the other way than the view over it.
        let content = Int32(clamping: -points)
        let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: axis == .vertical ? content : 0,
                            wheel2: axis == .horizontal ? content : 0, wheel3: 0)
        // With a key that is held it would zoom, or scroll the other way.
        event?.flags = []
        return event
    }
}
