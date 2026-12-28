import CoreGraphics
import Foundation

/// What is recorded.
enum RecordingTarget: Equatable {
    /// `rect` is in global AppKit points.
    case area(rect: CGRect, displayID: CGDirectDisplayID)
    case window(WindowInfo)
    case display(CGDirectDisplayID)

    /// The display recorded from; nil for a window, which may move.
    var displayID: CGDirectDisplayID? {
        switch self {
        case .area(_, let id), .display(let id): return id
        case .window: return nil
        }
    }
}

/// Where a movie's sound comes from. Each source has a track of its own, in
/// this order: a player that plays only one track plays the first.
enum SoundSource: CaseIterable {
    case microphone, computer
}

struct RecordingOptions: Equatable {
    var fps = 60
    /// The most pixels a movie is high; nil keeps the target's own.
    var maxHeight: Int?
    /// One pixel per point on a Retina display.
    var scaleTo1x = false
    var showsCursor = true
    /// What the Mac plays, but for this app's own sounds.
    var recordsComputerAudio = false
    var recordsMicrophone = false
    /// nil is the microphone chosen in System Settings.
    var microphoneID: String?
    /// One channel for each source instead of two.
    var isMono = false
    /// The two sounds are mixed into one track when the recording ends.
    var mergesSound = false
    var hidesNotifications = false
    /// Rings, keys or a camera are to be in the picture of a recorded window.
    var includesOverlays = false
    /// Recorded without the pointer, which is drawn in when it ends.
    var addsPointerAfter = false

    var sounds: [SoundSource] {
        SoundSource.allCases.filter { $0 == .microphone ? recordsMicrophone : recordsComputerAudio }
    }
}

enum RecordingState: Equatable {
    case idle
    /// Asked for; the first picture has not been taken yet.
    case starting
    case recording, paused, finishing

    /// There is something to stop.
    var isRunning: Bool { self != .idle && self != .finishing }
}

/// The size of a movie, and the piece of the target it shows.
struct MovieSize: Equatable {
    let width: Int, height: Int
    /// The target's size in points, less what rounding to whole pairs of
    /// pixels cut off.
    let points: CGSize

    var pixels: CGSize { CGSize(width: width, height: height) }
    /// Pixels in the movie per point of the target.
    var scale: CGFloat { points.height > 0 ? CGFloat(height) / points.height : 1 }

    /// The largest picture H.264 is written in. Larger ones go through an
    /// encoder that cannot keep up with a moving screen.
    private static let longest = 4096.0, shortest = 2304.0

    init(points: CGSize, displayScale: CGFloat, options: RecordingOptions) {
        let wanted = options.scaleTo1x ? 1 : displayScale
        let pixels = CGSize(width: points.width * wanted, height: points.height * wanted)
        let longer = max(pixels.width, pixels.height), shorter = min(pixels.width, pixels.height)
        let fit = min(1, Self.longest / longer, Self.shortest / shorter, options.maxHeight.map { CGFloat($0) / pixels.height } ?? 1)
        // H.264 takes only even sizes.
        func even(_ value: CGFloat) -> Int { max(Int(value + 0.001) / 2 * 2, 2) }
        width = even(pixels.width * fit)
        height = even(pixels.height * fit)
        // At its own size a pixel stays a pixel: the odd one is cut off, not
        // squeezed in.
        self.points = fit < 1 ? points : CGSize(width: CGFloat(width) / wanted, height: CGFloat(height) / wanted)
    }
}
