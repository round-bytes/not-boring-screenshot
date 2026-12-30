import AVFoundation

/// About how large the file will be, from how large the recording is: what
/// is on the screen decides that far more than any setting, and the
/// recording has already shown how much it takes.
struct SizeEstimate: Equatable {
    /// Bytes a second of the recording's pictures and of its sounds.
    var pictures: Double, sounds: Double

    init(fileSize: Int64, duration: TimeInterval, soundRate: Double) {
        let all = duration > 0 ? Double(fileSize) / duration : 0
        sounds = min(soundRate / 8, all)
        pictures = all - sounds
    }

    static func read(_ asset: AVURLAsset, duration: TimeInterval) async throws -> SizeEstimate {
        var rate = 0.0
        for sound in try await asset.loadTracks(withMediaType: .audio) { rate += Double(try await sound.load(.estimatedDataRate)) }
        let size = try asset.url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        return SizeEstimate(fileSize: Int64(size), duration: duration, soundRate: rate)
    }

    /// `scale` is the written width over the recording's.
    func bytes(seconds: TimeInterval, scale: Double, options: ExportOptions, isMuted: Bool) -> Int64 {
        var pictures = pictures
        if options.changesPictures { pictures *= min(scale, 1) * options.quality.share }
        let sounds = isMuted || self.sounds == 0 ? 0 : options.changesSound ? Double(options.soundRate) / 8 : self.sounds
        return Int64(((pictures + sounds) * seconds).rounded())
    }

    static func text(_ bytes: Int64) -> String {
        String(localized: .videoAboutSize(size: ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)))
    }
}
