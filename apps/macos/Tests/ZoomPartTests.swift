import AppKit
import XCTest
@testable import NotBoringScreenshot

/// Zooms placed by hand in the video editor.
@MainActor
final class ZoomPartTests: XCTestCase {
    private func added(_ parts: [ZoomPart], at time: Double, of duration: Double = 20) -> [ZoomPart] { parts.adding(at: time, duration: duration)?.parts ?? [] }
    private func spans(_ parts: [ZoomPart]) -> [[Double]] { parts.map { [$0.start, $0.end] } }

    func testOneIsAddedWhereThereIsRoom() {
        var parts = added([], at: 4)
        XCTAssertEqual(spans(parts), [[4, 7]])
        parts = added(parts, at: 2.5)
        XCTAssertEqual(spans(parts), [[1, 4], [4, 7]], "pushed back to fit before the next")
        XCTAssertNil(parts.adding(at: 5, duration: 20), "on another")
        XCTAssertNil(parts.adding(at: 0.5, spot: nil, duration: 20)?.parts.first { $0.length < ZoomPart.shortest })
        XCTAssertEqual(spans(added(parts, at: 19.5)).last, [17, 20], "at the end")
        XCTAssertNil([ZoomPart].init().adding(at: 0, duration: 0.5), "a recording too short for one")
        XCTAssertEqual(Set(added(parts, at: 12).map(\.id)).count, 3)
    }

    func testMovingAndStretchingStopAtTheNeighbours() {
        let parts = added(added([], at: 2), at: 10)                 // 2–5, 10–13
        let id = parts[0].id
        XCTAssertEqual(spans(parts.moving(id, to: 9, duration: 20))[0], [7, 10])
        XCTAssertEqual(spans(parts.moving(id, to: -3, duration: 20))[0], [0, 3])
        XCTAssertEqual(spans(parts.moving(.end, of: id, to: 15, duration: 20))[0], [2, 10])
        XCTAssertEqual(spans(parts.moving(.end, of: id, to: 0, duration: 20))[0], [2, 3], "never shorter than it takes to go in and out")
        XCTAssertEqual(spans(parts.moving(.start, of: parts[1].id, to: 0, duration: 20))[1], [5, 13])
    }

    func testThoseFromClicksComeAndGoAroundTheOthers() {
        let clicks: [ClickTrack.Click] = [.init(time: 3, x: 0.2, y: 0.2), .init(time: 12, x: 0.8, y: 0.8)]
        let model = VideoStyleModel(hasClicks: true, duration: 20, track: ClickTrack(clicks: clicks))
        model.zoomsOnClicks = true
        XCTAssertEqual(spans(model.zooms), [[2.5, 4.8], [11.5, 13.8]]); XCTAssertNil(model.style.zooms)
        model.moveZoom(model.zooms[0].id, to: 6)
        XCTAssertEqual(model.zooms.map(\.isFromClicks), [false, true])
        model.zoomsOnClicks = false
        XCTAssertEqual(spans(model.zooms), [[6, 8.3]].map { $0.map { ($0 * 10).rounded() / 10 } }, "changed by hand, so it stays")
        model.zoomsOnClicks = true
        XCTAssertEqual(model.zooms.count, 3)
        model.zooms.forEach { model.removeZoom($0.id) }
        XCTAssertEqual(model.zooms, []); XCTAssertTrue(model.style.isPlain, "nothing is left to draw")
        model.resetStyle()
        XCTAssertTrue(model.isUnchanged)
    }

    func testAPartHasItsOwnAmountAndSpot() {
        var part = ZoomPart(id: 0, start: 1, end: 5)
        let track = ClickTrack(pointer: [.init(time: 0, x: 0.2, y: 0.3), .init(time: 9, x: 0.2, y: 0.3)])
        XCTAssertEqual(ZoomPlan(parts: [part], track: track).state(at: 3).focus.x, 0.2, accuracy: 1e-9)
        XCTAssertEqual(ZoomPlan(parts: [part], track: track, follows: false).state(at: 3).focus.x, 0.2, accuracy: 1e-9, "that is for those from clicks")
        part.spot = CGPoint(x: 0.9, y: 0.8); part.scale = 3
        let state = ZoomPlan(parts: [part], track: track).state(at: 3)
        XCTAssertEqual(state.focus, CGPoint(x: 0.9, y: 0.8)); XCTAssertEqual(state.scale, 3); XCTAssertEqual(state.amount, 1)
        XCTAssertEqual(ZoomPlan(parts: [part], track: ClickTrack()).state(at: 6).amount, 0)
    }

    func testTheSpotIsWhereThePictureIsPressedAndStaysInside() {
        let size = CGSize(width: 200, height: 100)
        XCTAssertEqual(ZoomSpotPicker.spot(at: CGPoint(x: 100, y: 30), in: size, scale: 2), CGPoint(x: 0.5, y: 0.7))
        XCTAssertEqual(ZoomSpotPicker.spot(at: CGPoint(x: 0, y: 0), in: size, scale: 2), CGPoint(x: 0.25, y: 0.75))
    }

    func testTheLaneAddsMovesTrimsAndOpens() {
        let lane = ZoomLane(duration: 10), inset = ChromeDrawing.trimHandleWidth
        lane.frame = CGRect(x: 0, y: 0, width: 1000 + 2 * inset, height: 18)
        lane.parts = [ZoomPart(id: 7, start: 2, end: 5)]
        var log: [String] = []
        lane.onAdd = { log.append("add \($0)") }
        lane.onMove = { log.append("move \($0) \(($1 * 10).rounded() / 10)") }
        lane.onTrim = { log.append("\($1) \($0) \(($2 * 10).rounded() / 10)") }
        lane.onOpen = { log.append("open \($0)") }
        lane.press(at: inset + 800); lane.release()
        lane.press(at: inset + 300); lane.drag(to: inset + 302); lane.release()
        lane.press(at: inset + 300); lane.drag(to: inset + 400); lane.release()
        lane.press(at: inset + 499); lane.drag(to: inset + 600); lane.release()
        lane.press(at: inset + 201); lane.drag(to: inset + 100); lane.release()
        XCTAssertEqual(log, ["add 8.0", "open 7", "move 7 3.0", "end 7 6.0", "start 7 1.0"])
        XCTAssertEqual(lane.selected, 7)
        lane.isEnabled = false
        lane.press(at: inset + 800)
        XCTAssertEqual(log.count, 5)
    }

    func testAHandPlacedZoomIsWrittenIntoTheMovieWithoutAnyClicks() async throws {
        let folder = try makeTempFolder("ZoomPart")
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("movie.mp4")
        try await TestMedia.film(to: url, (0..<30).map { (Double($0) / 10, .warm) }, seconds: 3)
        let capture = Capture(id: UUID(), fileURL: url, pixelSize: CGSize(width: 320, height: 180), scale: 1, kind: .recording, screenRect: nil,
                              displayID: 1, createdAt: Date(), media: .video, duration: 3)
        let window = try await TrimWindowController(capture: capture, host: nil, screens: [CGRect(x: 0, y: 0, width: 1000, height: 700)])
        XCTAssertTrue(window.lane.isHidden)
        window.addZoom(at: 0)
        XCTAssertFalse(window.lane.isHidden); XCTAssertEqual(window.lane.parts.map(\.spot), [CGPoint(x: 0.5, y: 0.5)], "nobody knows where the pointer was")
        let before = try Data(contentsOf: url)
        window.done(nil)
        await window.finish()
        XCTAssertNotEqual(try Data(contentsOf: url), before)
        let again = try await TrimWindowController(capture: capture, host: nil, screens: [CGRect(x: 0, y: 0, width: 1000, height: 700)])
        again.addZoom(at: 0); again.removeZoom(0)
        XCTAssertTrue(again.lane.isHidden)
        again.discard(); window.discard()
    }

    /// The picture itself: a zoom on the upper right corner shows that corner.
    func testTheZoomShowsItsSpot() throws {
        let size = CGSize(width: 200, height: 100)
        let corner = CIImage(color: .red).cropped(to: CGRect(x: 150, y: 75, width: 50, height: 25))
        let picture = corner.composited(over: CIImage(color: .blue).cropped(to: CGRect(origin: .zero, size: size)))
        var style = VideoStyle()
        style.zooms = [ZoomPart(id: 0, start: 0, end: 4, scale: 3, spot: CGPoint(x: 1, y: 1))]
        let frame = StyledFrame(style: style, source: size, track: ClickTrack())
        func middle(_ time: Double) throws -> [UInt8] {
            var pixel = [UInt8](repeating: 0, count: 4)
            CIContext().render(frame.render(picture, at: time), toBitmap: &pixel, rowBytes: 4, bounds: CGRect(x: 130, y: 65, width: 1, height: 1), format: .RGBA8, colorSpace: nil)
            return pixel
        }
        XCTAssertGreaterThan(try middle(0)[2], 200); XCTAssertGreaterThan(try middle(2)[0], 200)
    }
}
