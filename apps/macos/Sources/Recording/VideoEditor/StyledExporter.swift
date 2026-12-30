import AVFoundation
import CoreImage

/// Writes a styled part of a recording: every picture is drawn anew.
enum StyledExporter {
    /// The pictures of `asset` in `style`.
    static func composition(for asset: AVAsset, style: VideoStyle, track: ClickTrack) async throws -> AVMutableVideoComposition {
        guard let pictures = try await asset.loadTracks(withMediaType: .video).first else { throw MovieWriter.Failure.nothingRecorded }
        let size = try await pictures.load(.naturalSize)
        // A Retina screen, when the track does not say.
        let pixelsPerPoint = track.pointsWide > 0 ? size.width / track.pointsWide : 2
        let scale = pixelsPerPoint * style.pointerSize
        let arrow = style.drawsPointer ? await PointerImage.arrow(scale: scale) : nil
        let frame = StyledFrame(style: style, source: size, track: track, pointer: arrow, shapes: style.drawsPointer ? track.shapes.map { $0.image(scale: scale) } : [])
        let composition = try await AVMutableVideoComposition.videoComposition(with: asset) { request in
            request.finish(with: frame.render(request.sourceImage, at: request.compositionTime.seconds), context: nil)
        }
        composition.renderSize = frame.canvas
        // A screen that stands still gives few pictures; a zoom needs them all.
        composition.frameDuration = CMTime(value: 1, timescale: 60)
        return composition
    }

    /// As `MovieExporter.export`, with `style` drawn in.
    static func export(_ source: URL, range: CMTimeRange, muteAudio: Bool, style: VideoStyle, track: ClickTrack, to destination: URL,
                       options: ExportOptions = ExportOptions(), progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws {
        let drawn = style.isPlain ? nil : try await composition(for: AVURLAsset(url: source), style: style, track: track)
        try await MovieExporter.export(source, range: range, muteAudio: muteAudio, to: destination, options: options,
                                       composition: drawn, progress: progress)
    }
}
