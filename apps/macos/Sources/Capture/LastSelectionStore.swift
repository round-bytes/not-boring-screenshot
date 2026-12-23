import CoreGraphics

/// The last area captured on each display, kept in the settings. Capture
/// Previous Area and All-In-One read the same one; recordings have a slot of
/// their own.
final class LastSelectionStore {
    private let settings: AppSettings
    private let displays: DisplayIdentifying
    private let slot: ReferenceWritableKeyPath<AppSettings, [PreviousArea]>

    init(settings: AppSettings, displays: DisplayIdentifying = SystemDisplays(),
         slot: ReferenceWritableKeyPath<AppSettings, [PreviousArea]> = \.lastSelections) {
        self.settings = settings
        self.displays = displays
        self.slot = slot
    }

    /// The display's last area in global AppKit points, on `screenFrame` as
    /// the display is now; nil when there is none or it no longer fits.
    func rect(for display: CGDirectDisplayID, screenFrame: CGRect) -> CGRect? {
        guard let uuid = displays.uuid(for: display), let last = settings[keyPath: slot].last(where: { $0.displayUUID == uuid }) else {
            return nil
        }
        return Self.globalRect(last.localRect, on: screenFrame)
    }

    /// `rect` (global AppKit points) becomes the display's last area.
    /// `screenFrame` is the display's frame, looked up when not given.
    func remember(_ rect: CGRect, display: CGDirectDisplayID, screenFrame: CGRect? = nil) {
        guard let uuid = displays.uuid(for: display), let frame = screenFrame ?? displays.frame(for: display) else { return }
        let area = PreviousArea(displayUUID: uuid, localRect: Geometry.displayLocalRect(fromGlobal: rect, screenFrame: frame),
                                globalRect: rect, screenFrame: frame)
        settings[keyPath: slot] = settings[keyPath: slot].filter { $0.displayUUID != uuid } + [area]
    }

    /// The newest area of all, for Capture Previous Area; nil when its
    /// display is gone or the area no longer fits it.
    func newest() -> (localRect: CGRect, globalRect: CGRect, display: CGDirectDisplayID)? {
        guard let last = settings[keyPath: slot].last, let id = displays.displayID(forUUID: last.displayUUID) else { return nil }
        // The display may have moved in the arrangement since.
        guard let global = Self.globalRect(last.localRect, on: displays.frame(for: id) ?? last.screenFrame) else { return nil }
        return (last.localRect, global, id)
    }

    /// A display-local rectangle in global points, or nil when it is not
    /// wholly on `screenFrame`.
    private static func globalRect(_ local: CGRect, on screenFrame: CGRect) -> CGRect? {
        let global = CGRect(x: screenFrame.minX + local.minX, y: screenFrame.maxY - local.maxY, width: local.width, height: local.height)
        // Display frames are whole points; a drag's corner may be off by less.
        guard !global.isEmpty, screenFrame.insetBy(dx: -0.5, dy: -0.5).contains(global) else { return nil }
        return global
    }
}
