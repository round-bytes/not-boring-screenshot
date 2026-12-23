import AppKit

/// Plays the shutter sound.
@MainActor
protocol SoundPlaying: AnyObject {
    func play(_ sound: ShutterSound)
}

/// macOS's own sounds, read from the system at run time (none is copied into
/// the app): `.standard` is the screen-capture sound macOS itself plays,
/// the rest are the system alert sounds of those names.
@MainActor
final class SoundPlayer: SoundPlaying {
    static let screenCaptureSound = URL(fileURLWithPath:
        "/System/Library/Components/CoreAudio.component/Contents/SharedSupport/SystemSounds/system/Screen Capture.aif")

    private var playing: NSSound?

    func play(_ sound: ShutterSound) {
        // Tests never make a sound on the machine running them.
        guard ScreenPresence.isEnabled, let nsSound = Self.sound(for: sound) else { return }
        playing?.stop()
        playing = nsSound
        nsSound.play()
    }

    static func sound(for sound: ShutterSound) -> NSSound? {
        switch sound {
        case .standard:
            if FileManager.default.fileExists(atPath: screenCaptureSound.path),
               let system = NSSound(contentsOf: screenCaptureSound, byReference: true) {
                return system
            }
            return NSSound(named: "Tink")
        default:
            return NSSound(named: sound.systemName)
        }
    }
}

extension ShutterSound {
    /// The name of the system sound (`NSSound(named:)`).
    var systemName: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
}
