import Carbon.HIToolbox
import Foundation

/// A key that cancels the selection overlay no matter which window or app
/// has the keyboard.
protocol CancelKeyRegistering: AnyObject {
    func enable(_ handler: @escaping () -> Void)
    func disable()
}

/// Esc as a system-wide hot key, registered only while the overlay is up.
/// A hot key needs no permission and is delivered even when the overlay's
/// panel did not become key, so Esc always cancels.
final class EscapeHotKey: CancelKeyRegistering {
    private static let signature: OSType = 0x4E42_5345   // "NBSE"
    private var hotKey: EventHotKeyRef?
    private var eventHandler: EventHandlerRef?
    private var handler: (() -> Void)?

    deinit { disable() }

    func enable(_ handler: @escaping () -> Void) {
        disable()
        self.handler = handler
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetEventDispatcherTarget(), { _, event, userData in
            guard let event, let userData else { return OSStatus(eventNotHandledErr) }
            var id = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                           nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            // Other hot keys (the capture shortcuts) are left to their own handler.
            guard status == noErr, id.signature == EscapeHotKey.signature else { return OSStatus(eventNotHandledErr) }
            let key = Unmanaged<EscapeHotKey>.fromOpaque(userData).takeUnretainedValue()
            DispatchQueue.main.async { key.handler?() }
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &eventHandler)
        RegisterEventHotKey(UInt32(kVK_Escape), 0, EventHotKeyID(signature: Self.signature, id: 1),
                            GetEventDispatcherTarget(), 0, &hotKey)
    }

    func disable() {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        if let eventHandler { RemoveEventHandler(eventHandler) }
        hotKey = nil
        eventHandler = nil
        handler = nil
    }
}
