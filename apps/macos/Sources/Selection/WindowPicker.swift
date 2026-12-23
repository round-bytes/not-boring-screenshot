import CoreGraphics

enum WindowPicker {
    /// The front-most window whose frame contains `p`. `windows` is ordered
    /// front to back.
    static func window(at p: CGPoint, in windows: [WindowInfo]) -> WindowInfo? {
        windows.first { $0.frame.contains(p) }
    }
}
