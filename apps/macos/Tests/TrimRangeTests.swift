import XCTest
@testable import NotBoringScreenshot

/// What is kept of a recording, and where that is on the strip.
final class TrimRangeTests: XCTestCase {
    func testItStartsWhole() {
        let range = TrimRange(duration: 10)
        XCTAssertTrue(range.isWhole); XCTAssertEqual(range.start, 0); XCTAssertEqual(range.end, 10); XCTAssertEqual(range.length, 10)
    }

    func testTheEndsMoveWithinTheRecording() {
        var range = TrimRange(duration: 10)
        range.move(.start, to: 2); range.move(.end, to: 7)
        XCTAssertEqual(range.start, 2); XCTAssertEqual(range.end, 7); XCTAssertEqual(range.length, 5); XCTAssertFalse(range.isWhole)
        XCTAssertEqual(range.timeRange.start.seconds, 2, accuracy: 0.001); XCTAssertEqual(range.timeRange.end.seconds, 7, accuracy: 0.001)
        range.move(.start, to: -3); range.move(.end, to: 30)
        XCTAssertTrue(range.isWhole)
    }

    func testTheEndsNeverMeet() {
        var range = TrimRange(duration: 10)
        range.move(.end, to: 4); range.move(.start, to: 9)
        XCTAssertEqual(range.start, 4 - TrimRange.shortest, accuracy: 0.0001); XCTAssertEqual(range.end, 4)
        range.move(.end, to: 0)
        XCTAssertEqual(range.length, TrimRange.shortest, accuracy: 0.0001)
        // One shorter than that stays whole.
        var short = TrimRange(duration: 0.04)
        short.move(.start, to: 0.03); short.move(.end, to: 0)
        XCTAssertTrue(short.isWhole)
    }

    func testATimeIsKeptInTheRange() {
        var range = TrimRange(duration: 10)
        range.move(.start, to: 2); range.move(.end, to: 7)
        XCTAssertEqual([0, 5, 9].map(range.clamp), [2, 5, 7])
    }

    func testPlacesOnTheStrip() {
        let w = ChromeDrawing.trimHandleWidth, layout = TrimStripLayout(bounds: CGRect(x: 0, y: 0, width: 200 + 2 * w, height: 44), duration: 10)
        XCTAssertEqual(layout.track, CGRect(x: w, y: 0, width: 200, height: 44))
        XCTAssertEqual(layout.x(of: 0), w); XCTAssertEqual(layout.x(of: 5), w + 100); XCTAssertEqual(layout.x(of: 10), w + 200)
        XCTAssertEqual(layout.time(at: w + 100), 5, accuracy: 0.0001)
        XCTAssertEqual(layout.time(at: -50), 0); XCTAssertEqual(layout.time(at: 900), 10)
        var range = TrimRange(duration: 10)
        range.move(.start, to: 5)
        XCTAssertEqual(layout.handle(.start, of: range), CGRect(x: 100, y: 0, width: w, height: 44), "outside of what is kept")
        XCTAssertEqual(layout.handle(.end, of: range), CGRect(x: w + 200, y: 0, width: w, height: 44))
    }

    func testWhatAPressTakes() {
        let w = ChromeDrawing.trimHandleWidth, layout = TrimStripLayout(bounds: CGRect(x: 0, y: 0, width: 200 + 2 * w, height: 44), duration: 10)
        var range = TrimRange(duration: 10)
        range.move(.start, to: 4); range.move(.end, to: 6)
        let start = layout.x(of: 4), end = layout.x(of: 6)
        XCTAssertEqual(layout.edge(at: start - w / 2, of: range), .start); XCTAssertEqual(layout.edge(at: end + w / 2, of: range), .end)
        XCTAssertEqual(layout.edge(at: start - w - 3, of: range), .start, "a little beside it"); XCTAssertEqual(layout.edge(at: end + w + 3, of: range), .end)
        XCTAssertNil(layout.edge(at: (start + end) / 2, of: range)); XCTAssertNil(layout.edge(at: w + 5, of: range))
        // As close as they get, each side has its own.
        range.move(.end, to: 4)
        XCTAssertEqual(layout.edge(at: layout.x(of: range.start) - 2, of: range), .start)
        XCTAssertEqual(layout.edge(at: layout.x(of: range.end) + 2, of: range), .end)
    }

    /// Each shows what is under it, the one cut off at the end too.
    func testThePicturesAreWhereTheirTimesAre() {
        let layout = TrimStripLayout(bounds: CGRect(x: 0, y: 0, width: 400 + 2 * ChromeDrawing.trimHandleWidth, height: 40), duration: 8)
        for (found, expected) in zip(layout.pictureTimes(aspect: 2), [0.8, 2.4, 4, 5.6, 7.2]) { XCTAssertEqual(found, expected, accuracy: 0.0001) }
        let cut = layout.pictureTimes(aspect: 1.9)
        XCTAssertEqual(cut.count, 6); XCTAssertEqual(cut[0], 0.76, accuracy: 0.0001); XCTAssertEqual(cut[5], 7.8, accuracy: 0.0001)
        XCTAssertLessThanOrEqual(layout.pictureTimes(aspect: 0.01).count, 20, "a very tall one does not take hundreds")
        XCTAssertEqual(layout.pictureTimes(aspect: 100), [4])
    }

    func testTimesAreWrittenToTheTenth() {
        XCTAssertEqual([0, 3.44, 59.96, 65.5, 3725.02].map(RecordingTime.exact), ["0:00.0", "0:03.4", "1:00.0", "1:05.5", "1:02:05.0"])
    }
}
