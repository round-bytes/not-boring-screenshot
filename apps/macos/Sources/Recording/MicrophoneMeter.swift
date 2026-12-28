import CoreMedia

/// How loud the microphone is, from its samples: a reading ten times a second,
/// and word of one that has given nothing but silence.
final class MicrophoneMeter: @unchecked Sendable {
    struct Reading: Equatable {
        /// 0 to 1, spread as loudness is heard.
        let level: Float
        /// True once, when the first seconds were all silence.
        let isSilentFromTheStart: Bool
    }

    static let interval = 0.1, silenceAfter = 3.0
    /// About -66 dB: below the noise of any open microphone.
    static let silence: Float = 0.0005
    private static let floor: Float = -60

    // Only the microphone's own thread comes here.
    private var peak: Float = 0, gathered = 0.0, silent = 0.0
    private var hasHeard = false, hasTold = false

    func take(_ sample: CMSampleBuffer) -> Reading? {
        guard let block = sample.dataBuffer else { return nil }
        var length = 0
        var pointer: UnsafeMutablePointer<CChar>?
        guard CMBlockBufferGetDataPointer(block, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &length,
                                          dataPointerOut: &pointer) == kCMBlockBufferNoErr, let pointer else { return nil }
        var peak: Float = 0
        pointer.withMemoryRebound(to: Float.self, capacity: length / 4) { values in
            for index in 0..<length / 4 { peak = max(peak, abs(values[index])) }
        }
        return take(peak: peak, duration: sample.duration.seconds)
    }

    func take(peak value: Float, duration: Double) -> Reading? {
        peak = max(peak, value)
        gathered += duration
        guard gathered >= Self.interval - 1e-9 else { return nil }
        if peak > Self.silence { hasHeard = true } else if !hasHeard { silent += gathered }
        let tell = !hasHeard && !hasTold && silent >= Self.silenceAfter - 1e-9
        if tell { hasTold = true }
        let decibels = 20 * log10(max(peak, 1e-6))
        let level = min(max((decibels - Self.floor) / -Self.floor, 0), 1)
        (self.peak, gathered) = (0, 0)
        return Reading(level: level, isSilentFromTheStart: tell)
    }
}
