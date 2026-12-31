import CoreGraphics
import Foundation

/// A window and where it is, as the system lists them from front to back.
struct StackedWindow: Equatable {
    let id: CGWindowID
    /// Global, from the main display's upper left corner.
    let frame: CGRect
    let layer: Int
    var isVisible = true
}

/// Which windows a scrolling capture shows: the one that is scrolled and what
/// is behind it. What floats over it (a video call, a notice, the Dock) would
/// be in every frame at the same place while the page moves, and what opens
/// meanwhile would cover the page.
enum ScrolledWindow {
    /// An ordinary window that takes up this much of the area is the one.
    private static let share = 0.5

    /// `windows` go from front to back. Nil when no window is scrolled.
    static func andBehind(in area: CGRect, of windows: [StackedWindow]) -> [CGWindowID]? {
        let visible = windows.filter(\.isVisible)
        guard area.width > 0, area.height > 0, let first = visible.firstIndex(where: { window in
            let part = window.frame.intersection(area)
            return window.layer == 0 && !part.isNull && part.width * part.height >= share * area.width * area.height
        }) else { return nil }
        return visible[first...].map(\.id)
    }

    /// What is on the screen now, front to back, but for this app's own
    /// windows that captures leave out.
    static func listed(keptOwn: Set<CGWindowID>, own: pid_t = getpid()) -> [StackedWindow] {
        let list = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []
        return list.compactMap { window in
            guard let id = window[kCGWindowNumber as String] as? CGWindowID, let layer = window[kCGWindowLayer as String] as? Int,
                  let bounds = window[kCGWindowBounds as String] as? NSDictionary, let frame = CGRect(dictionaryRepresentation: bounds),
                  window[kCGWindowOwnerPID as String] as? pid_t != own || keptOwn.contains(id) else { return nil }
            return StackedWindow(id: id, frame: frame, layer: layer, isVisible: (window[kCGWindowAlpha as String] as? Double ?? 1) > 0)
        }
    }
}
