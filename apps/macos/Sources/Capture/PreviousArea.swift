import AppKit

/// The last area captured on one display. Capture Previous Area takes the
/// newest again; All-In-One starts from the one of its display.
struct PreviousArea: Codable, Equatable {
    /// The display's UUID, stable across reconnects and launches.
    let displayUUID: String
    /// Display-local points, as the capturer takes them.
    let localRect: CGRect
    /// Global AppKit points and the display's frame, when captured.
    let globalRect: CGRect
    let screenFrame: CGRect
}

/// Maps display IDs (which change across reconnects) to stable UUIDs.
protocol DisplayIdentifying {
    func uuid(for id: CGDirectDisplayID) -> String?
    func displayID(forUUID uuid: String) -> CGDirectDisplayID?
    /// The display's frame in global AppKit points; nil when not connected.
    func frame(for id: CGDirectDisplayID) -> CGRect?
}

struct SystemDisplays: DisplayIdentifying {
    func uuid(for id: CGDirectDisplayID) -> String? {
        guard let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() else { return nil }
        return CFUUIDCreateString(nil, uuid) as String?
    }

    func displayID(forUUID uuid: String) -> CGDirectDisplayID? {
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &count) == .success, count > 0 else { return nil }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetActiveDisplayList(count, &ids, &count) == .success else { return nil }
        return ids.prefix(Int(count)).first { self.uuid(for: $0) == uuid }
    }

    func frame(for id: CGDirectDisplayID) -> CGRect? {
        MainActor.assumeIsolated { NSScreen.screen(for: id)?.frame }
    }
}
