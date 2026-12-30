import AVFoundation
import CoreImage
import XCTest
@testable import NotBoringScreenshot

/// The video editor's styles: the canvas, the zoom, the clicks and the movie
/// that is written.
final class VideoStyleTests: XCTestCase {
    private var folder: URL!

    override func setUp() async throws { folder = try makeTempFolder("VideoStyle") }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: folder) }

    func testTheCanvasTakesItsShape() {
        let source = CGSize(width: 320, height: 180)
        var style = VideoStyle()
        XCTAssertEqual(style.canvas(for: source), source)
        style.shape = .square
        XCTAssertEqual(style.canvas(for: source), CGSize(width: 320, height: 320))
        style.shape = .vertical
        XCTAssertEqual(style.canvas(for: source), CGSize(width: 180, height: 320))
        XCTAssertEqual(style.frame(of: source, on: CGSize(width: 180, height: 320)), CGRect(x: 0, y: 110, width: 180, height: 101))
        style.shape = .original
        style.backdrop = .white
        style.padding = 0.1
        let frame = style.frame(of: source, on: source)
        XCTAssertEqual(frame.height, 144)
        XCTAssertEqual(frame.midX, 160, accuracy: 1)
    }

    private func plan(_ track: ClickTrack) -> ZoomPlan { ZoomPlan(parts: .fromClicks(track.clicks), track: track) }

    func testClicksMakeZoomsThatEaseAndJoin() {
        let plan = plan(ClickTrack(clicks: [.init(time: 2, x: 0.1, y: 0.9), .init(time: 3, x: 0.8, y: 0.2), .init(time: 20, x: 0.5, y: 0.5)]))
        XCTAssertEqual(plan.state(at: 0).amount, 0)
        XCTAssertEqual(plan.state(at: 2.2).amount, 1)
        XCTAssertEqual(plan.state(at: 2).focus, CGPoint(x: 0.1, y: 0.9))
        XCTAssertEqual(plan.state(at: 3.5).focus.x, 0.8, accuracy: 1e-9)
        XCTAssertEqual(plan.state(at: 3.5).amount, 1, "the two clicks share one stretch")
        XCTAssertEqual(plan.state(at: 10).amount, 0)
        XCTAssertGreaterThan(plan.state(at: 20).amount, 0.9)
    }

    func testACropNeverReachesPastAnEdge() {
        XCTAssertEqual(ZoomPlan.crop(scale: 2, focus: CGPoint(x: 0, y: 1)), CGRect(x: 0, y: 0.5, width: 0.5, height: 0.5))
        XCTAssertEqual(ZoomPlan.crop(scale: 1, focus: CGPoint(x: 0.9, y: 0.9)), CGRect(x: 0, y: 0, width: 1, height: 1))
    }

    func testTheTrackIsKeptBesideTheMovieAndCutWithIt() {
        let movie = folder.appendingPathComponent("a.mp4")
        let track = ClickTrack(clicks: [.init(time: 1, x: 0.5, y: 0.5), .init(time: 5, x: 0.2, y: 0.2)])
        track.write(beside: movie)
        XCTAssertEqual(ClickTrack.read(beside: movie), track)
        XCTAssertEqual(track.cut(from: 4, to: 6).clicks, [.init(time: 1, x: 0.2, y: 0.2)])
        ClickTrack().write(beside: movie)
        XCTAssertFalse(FileManager.default.fileExists(atPath: ClickTrack.url(beside: movie).path))
    }

    func testAStyledMovieHasTheNewShapeAndItsBackdrop() async throws {
        let source = folder.appendingPathComponent("source.mp4"), made = folder.appendingPathComponent("styled.mp4")
        try await TestMedia.film(to: source, (0..<20).map { (Double($0) / 10, .warm) }, seconds: 2, sounds: [.computer: [(0, 0.5)]])
        var style = VideoStyle()
        style.shape = .square
        style.backdrop = .white
        style.padding = 0.1
        style.zoomsOnClicks = true
        style.motionBlur = 1
        style.showsClicks = true
        let range = CMTimeRange(start: CMTime(seconds: 0.5, preferredTimescale: 600), duration: CMTime(seconds: 1, preferredTimescale: 600))
        try await StyledExporter.export(source, range: range, muteAudio: false, style: style,
                                        track: ClickTrack(clicks: [.init(time: 1, x: 0.5, y: 0.5)]), to: made)
        let asset = AVURLAsset(url: made)
        let videos = try await asset.loadTracks(withMediaType: .video)
        let size = try await XCTUnwrap(videos.first).load(.naturalSize)
        XCTAssertEqual(size, CGSize(width: 320, height: 320))
        let duration = try await asset.load(.duration).seconds
        XCTAssertEqual(duration, 1, accuracy: 0.1)
        let sounds = try await asset.loadTracks(withMediaType: .audio)
        XCTAssertEqual(sounds.count, 1)
        let generator = AVAssetImageGenerator(asset: asset)
        let picture = try await generator.image(at: CMTime(seconds: 0.5, preferredTimescale: 600)).image
        let corner = try pixel(picture, x: 4, y: 4), middle = try pixel(picture, x: 160, y: 160)
        XCTAssertGreaterThan(corner.min() ?? 0, 200, "the backdrop is light: \(corner)")
        XCTAssertGreaterThan(Int(middle[0]) - Int(middle[2]), 60, "the recording is warm: \(middle)")
    }

    /// A picture of one styled frame, for looking at.
    func testRenderAFrame() throws {
        guard let path = ProcessInfo.processInfo.environment["NBS_SNAPSHOT_DIR"] else { throw XCTSkip("NBS_SNAPSHOT_DIR is not set") }
        let size = CGSize(width: 640, height: 360)
        let checks = CIFilter(name: "CICheckerboardGenerator", parameters: ["inputWidth": 40])!.outputImage!.cropped(to: CGRect(origin: .zero, size: size))
        var style = VideoStyle()
        style.backdrop = .ocean
        style.shape = .square
        style.showsClicks = true
        style.zoomsOnClicks = true
        let frame = StyledFrame(style: style, source: size, track: ClickTrack(clicks: [.init(time: 1, x: 0.3, y: 0.7)]))
        let picture = try XCTUnwrap(CIContext().createCGImage(frame.render(checks, at: 1.15), from: CGRect(origin: .zero, size: frame.canvas)))
        try ImageFileWriter.writePNG(picture, scale: 1, to: URL(fileURLWithPath: path).appendingPathComponent("styled-frame.png"))
    }

    private func pixel(_ image: CGImage, x: Int, y: Int) throws -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: 4)
        let context = try XCTUnwrap(CGContext(data: &bytes, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: -x, y: -(image.height - 1 - y), width: image.width, height: image.height))
        return Array(bytes[0..<3])
    }
}
