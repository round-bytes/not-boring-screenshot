import AVFoundation
import CoreImage
import SwiftUI
import XCTest
@testable import NotBoringScreenshot

/// The pointer followed and drawn afterwards, and what the editor writes.
final class PointerAndOutputTests: XCTestCase {
    private var folder: URL!

    override func setUp() async throws { folder = try makeTempFolder("PointerAndOutput") }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: folder) }

    func testATrackFromBeforeThePointerStillReads() throws {
        let movie = folder.appendingPathComponent("a.mp4")
        try Data(#"{"clicks":[{"time":1,"x":0.5,"y":0.5}]}"#.utf8).write(to: ClickTrack.url(beside: movie))
        XCTAssertEqual(ClickTrack.read(beside: movie), ClickTrack(clicks: [.init(time: 1, x: 0.5, y: 0.5)]))
    }

    func testThePathRunsBetweenSamplesAndEvensOutAShake() throws {
        let path = PointerPath(samples: [.init(time: 0, x: 0, y: 0), .init(time: 1, x: 1, y: 0.5)])
        XCTAssertEqual(path.position(at: 0.5), CGPoint(x: 0.5, y: 0.25))
        XCTAssertEqual(path.position(at: 9), CGPoint(x: 1, y: 0.5))
        XCTAssertNil(PointerPath(samples: []).position(at: 0))
        let shaky = PointerPath(samples: (0..<60).map { .init(time: Double($0) / 30, x: $0.isMultiple(of: 2) ? 0.4 : 0.6, y: 0.5) })
        XCTAssertEqual(try XCTUnwrap(shaky.position(at: 1, window: 0.5)).x, 0.5, accuracy: 0.05)
    }

    func testTheZoomFollowsThePointer() {
        let pointer: [ClickTrack.Click] = (0...60).map { .init(time: Double($0) / 10, x: $0 < 25 ? 0.2 : 0.8, y: 0.5) }
        let plan = ZoomPlan(parts: .fromClicks([.init(time: 2, x: 0.2, y: 0.5)]), track: ClickTrack(clicks: [.init(time: 2, x: 0.2, y: 0.5)], pointer: pointer))
        XCTAssertEqual(plan.state(at: 2).focus.x, 0.2, accuracy: 0.01)
        XCTAssertEqual(plan.state(at: 3.5).focus.x, 0.8, accuracy: 0.01, "the pointer went right and the view with it")
    }

    func testThePointerIsDrawnWhereItWas() throws {
        let size = CGSize(width: 100, height: 100)
        var style = VideoStyle.pointerOnly
        style.pointerSmoothing = 0
        let square = PointerImage(image: CIImage(color: .red).cropped(to: CGRect(x: 0, y: 0, width: 10, height: 10)), hotSpot: .zero)
        let frame = StyledFrame(style: style, source: size, track: ClickTrack(pointer: [.init(time: 0, x: 0.5, y: 0.5)]), pointer: square)
        let picture = try XCTUnwrap(CIContext().createCGImage(frame.render(CIImage(color: .black).cropped(to: CGRect(origin: .zero, size: size)), at: 0),
                                                              from: CGRect(origin: .zero, size: size)))
        // Below and to the right of the point it points at.
        XCTAssertGreaterThan(try red(of: picture, x: 55, y: 55), 200)
        XCTAssertLessThan(try red(of: picture, x: 45, y: 45), 50)
    }

    @MainActor
    func testThePointerIsDrawnAsItLookedThen() throws {
        func shape(_ color: NSColor) throws -> PointerShape {
            let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 20, pixelsHigh: 20, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                                        isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
            color.setFill(); CGRect(x: 0, y: 0, width: 20, height: 20).fill()
            NSGraphicsContext.restoreGraphicsState()
            return PointerShape(picture: try XCTUnwrap(bitmap.representation(using: .png, properties: [:])), width: 10, height: 10, hotX: 5, hotY: 5)
        }
        let size = CGSize(width: 100, height: 100), whole = CGRect(origin: .zero, size: size)
        var track = ClickTrack(pointer: [.init(time: 0, x: 0.5, y: 0.5)])
        let red = try shape(.red), blue = try shape(.blue)
        track.note(red, at: 0.5); track.note(red, at: 1); track.note(blue, at: 2); track.note(red, at: 3)
        XCTAssertEqual(track.shapes, [red, blue]); XCTAssertEqual(track.looks.map(\.index), [0, 1, 0])
        let frame = StyledFrame(style: .pointerOnly, source: size, track: track, shapes: track.shapes.map { $0.image(scale: 1) })
        func shown(_ time: Double) throws -> UInt8 {
            try self.red(of: try XCTUnwrap(CIContext().createCGImage(frame.render(CIImage(color: .black).cropped(to: whole), at: time), from: whole)), x: 50, y: 50)
        }
        XCTAssertGreaterThan(try shown(0), 200, "before the first look too"); XCTAssertLessThan(try shown(2.5), 80); XCTAssertGreaterThan(try shown(3.5), 200)
        let cut = track.cut(from: 2.5, to: 4)
        XCTAssertEqual(cut.looks, [.init(time: 0, index: 1), .init(time: 0.5, index: 0)])
        let movie = folder.appendingPathComponent("b.mp4")
        track.write(beside: movie)
        XCTAssertEqual(ClickTrack.read(beside: movie), track)
    }

    /// A hand is a hand, and the same one is not made twice.
    @MainActor
    func testTheSystemsPointersAreTold() throws {
        var cursor = NSCursor.pointingHand
        let shapes = PointerShapes { cursor }
        let hand = try XCTUnwrap(shapes.now())
        XCTAssertEqual(shapes.now(), hand)
        XCTAssertEqual(hand.width, cursor.image.size.width); XCTAssertEqual(hand.hotX, cursor.hotSpot.x)
        cursor = .iBeam
        XCTAssertNotEqual(shapes.now(), hand)
        XCTAssertNil(PointerShapes { nil }.now())
        XCTAssertNotNil(hand.image(scale: 4))
    }

    /// The Style popover, for looking at.
    @MainActor
    func testRenderThePopover() throws {
        guard let path = ProcessInfo.processInfo.environment["NBS_SNAPSHOT_DIR"] else { throw XCTSkip("NBS_SNAPSHOT_DIR is not set") }
        let view = NSHostingView(rootView: VideoStyleView(model: VideoStyleModel(hasClicks: true, hasTake: true)))
        view.frame = CGRect(origin: .zero, size: view.fittingSize)
        let window = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            .write(to: URL(fileURLWithPath: path).appendingPathComponent("style-popover.png"))
    }

    private func red(of image: CGImage, x: Int, y: Int) throws -> UInt8 {
        var bytes = [UInt8](repeating: 0, count: 4)
        let context = try XCTUnwrap(CGContext(data: &bytes, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: -x, y: -(image.height - 1 - y), width: image.width, height: image.height))
        return bytes[0]
    }

    func testAMovieCanBeSmallerQuieterAndMono() async throws {
        let source = folder.appendingPathComponent("source.mp4"), made = folder.appendingPathComponent("made.mp4")
        try await TestMedia.film(to: source, (0..<20).map { (Double($0) / 10, .warm) }, seconds: 2,
                                 sounds: [.computer: [(0, 0.5)], .microphone: [(0, 0.5)]])
        let options = ExportOptions(quality: .veryLow, fit: .height(90), volume: 0.5, isMono: true)
        try await MovieExporter.export(source, range: CMTimeRange(start: .zero, duration: CMTime(seconds: 2, preferredTimescale: 600)),
                                       muteAudio: false, to: made, options: options)
        let asset = AVURLAsset(url: made)
        let pictures = try await asset.loadTracks(withMediaType: .video)
        let size = try await XCTUnwrap(pictures.first).load(.naturalSize)
        XCTAssertEqual(size, CGSize(width: 160, height: 90))
        let sounds = try await TestMedia.sound(of: made)
        XCTAssertEqual(sounds.count, 1, "mixed into one")
        XCTAssertEqual(sounds.first?.count, 1, "one channel")
    }

    func testTheTakeIsKeptBesideTheMovieThatShowsThePointer() async throws {
        let movie = folder.appendingPathComponent("movie.mp4")
        try await TestMedia.film(to: movie, (0..<10).map { (Double($0) / 10, .grey) }, seconds: 1, sounds: [.computer: [(0, 0.5)]])
        let before = try Data(contentsOf: movie)
        try await PointerTake.draw(into: movie, track: ClickTrack(pointer: [.init(time: 0, x: 0.5, y: 0.5)], pointsWide: 320))
        XCTAssertEqual(try Data(contentsOf: PointerTake.url(beside: movie)), before)
        XCTAssertNotEqual(try Data(contentsOf: movie), before)
    }
}
