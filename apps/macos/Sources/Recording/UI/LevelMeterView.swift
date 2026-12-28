import AppKit

/// A bar that fills with the microphone's loudness.
final class LevelMeterView: NSView {
    static let width: CGFloat = 44, thickness: CGFloat = 5

    var level: Float = 0 {
        didSet {
            guard level != oldValue else { return }
            needsDisplay = true
            setAccessibilityValue(NSNumber(value: level))
        }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.levelIndicator)
        setAccessibilityLabel(String(localized: .recordingMicrophoneLevel))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func draw(_ dirtyRect: NSRect) {
        let track = CGRect(x: bounds.minX, y: bounds.midY - Self.thickness / 2, width: bounds.width, height: Self.thickness)
        NSColor.quaternaryLabelColor.setFill()
        NSBezierPath(roundedRect: track, xRadius: Self.thickness / 2, yRadius: Self.thickness / 2).fill()
        guard level > 0 else { return }
        var filled = track
        filled.size.width = max(Self.thickness, track.width * CGFloat(level))
        NSColor.systemGreen.setFill()
        NSBezierPath(roundedRect: filled, xRadius: Self.thickness / 2, yRadius: Self.thickness / 2).fill()
    }
}
