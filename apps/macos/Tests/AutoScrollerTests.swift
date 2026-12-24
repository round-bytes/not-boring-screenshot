import CoreMedia
import XCTest
@testable import NotBoringScreenshot

/// When it scrolls, how far and which way, in made-up time.
@MainActor
final class AutoScrollerTests: XCTestCase {
    private typealias Step = FakeScrolls.Step
    private var time: MadeUpTime!
    private var scrolls: FakeScrolls!
    private var place = AutoScroller.Place(area: .zero, isUnderPointer: true, axis: nil)
    private var scroller: AutoScroller!
    private var states: [AutoScroller.State] = []

    override func setUp() async throws {
        time = MadeUpTime(); scrolls = FakeScrolls(); states = []
        place = AutoScroller.Place(area: CGRect(x: 100, y: 100, width: 300, height: 800), isUnderPointer: true, axis: nil)
        scroller = AutoScroller(scrolls, place: { [unowned self] in place }, now: { [time] in time!.now }, later: { [time] in time!.later($0, $1) })
        scroller.onState = { [unowned self] in states.append($0) }
    }

    private func start() {
        scroller.start()
        scroller.pushed(.first)
    }

    /// Begins, up to the first step.
    private func begin() {
        start()
        time.pass(0.32)
        XCTAssertEqual(scrolls.steps.count, 1)
    }

    /// What came of a step, and time for the next one.
    private func answer(_ push: Push) {
        scroller.pushed(push)
        time.pass(0.08)
    }

    private var points: [Int] { scrolls.steps.map(\.points) }

    // MARK: Pace

    func testTheFirstStepComesAMomentAfterTheStart() {
        time.pass(1)
        XCTAssertTrue(scrolls.steps.isEmpty); XCTAssertEqual(scroller.state, .off)
        scroller.start()
        XCTAssertEqual(scroller.state, .scrolling)
        time.pass(1)
        XCTAssertTrue(scrolls.steps.isEmpty, "the area was not seen yet")
        scroller.pushed(.first)
        time.pass(0.28)
        XCTAssertTrue(scrolls.steps.isEmpty)
        time.pass(0.04)
        XCTAssertEqual(scrolls.steps, [Step(points: 120, axis: .vertical)])
    }

    func testStepIsAQuarterOfTheSelectionUpTo120() {
        for (height, step) in [(200, 50), (480, 120), (1000, 120), (40, 10)] {
            place.area.size.height = CGFloat(height)
            start()
            time.pass(0.32)
            XCTAssertEqual(points.last, step, "\(height)")
            scroller.stop()
        }
    }

    func testNextStepWaitsForAnOutcome() {
        begin()
        time.pass(0.3)
        XCTAssertEqual(scrolls.steps.count, 1)
        answer(.appended(added: 240))
        XCTAssertEqual(scrolls.steps.count, 2)
        time.pass(0.2)
        XCTAssertEqual(scrolls.steps.count, 2, "an outcome is for one step")
    }

    func testStepsAreAtLeast60msApart() {
        var times: [TimeInterval] = []
        scrolls.onStep = { [unowned self] _ in
            times.append(time.now)
            scroller.pushed(.appended(added: 240))
        }
        start()
        time.pass(2)
        XCTAssertGreaterThan(times.count, 20, "nor much more")
        for (earlier, later) in zip(times, times.dropFirst()) { XCTAssertGreaterThanOrEqual(later - earlier, 0.06 - 1e-6) }
    }

    // MARK: The pointer

    func testNoStepsWhilePointerIsOutside() {
        place.isUnderPointer = false
        start()
        XCTAssertEqual(states, [.pointerOutside], "at once")
        time.pass(2)
        XCTAssertTrue(scrolls.steps.isEmpty)
        place.isUnderPointer = true
        time.pass(0.04)
        XCTAssertEqual(scrolls.steps.count, 1); XCTAssertEqual(states, [.pointerOutside, .scrolling])
        scroller.pushed(.appended(added: 240))
        place.isUnderPointer = false
        time.pass(1)
        XCTAssertEqual(scrolls.steps.count, 1); XCTAssertEqual(scroller.state, .pointerOutside)
    }

    /// Nothing moves because nothing scrolls.
    func testWaitingForThePointerIsNotTheEnd() {
        place.axis = .vertical
        begin()
        answer(.noMotion)
        answer(.noMotion)
        XCTAssertEqual(scrolls.steps.count, 3)
        place.isUnderPointer = false
        time.pass(5)
        place.isUnderPointer = true
        time.pass(0.04)
        XCTAssertEqual(scroller.state, .scrolling); XCTAssertEqual(scrolls.steps.count, 4)
        answer(.noMotion)
        XCTAssertEqual(scroller.state, .scrolling, "it counts from the start again")
    }

    // MARK: The end

    func testThreeNoMotionsOverASecondEndIt() {
        place.axis = .vertical
        var times: [TimeInterval] = []
        scrolls.onStep = { [unowned self] _ in
            times.append(time.now)
            scroller.pushed(.noMotion)
        }
        start()
        time.pass(0.32 + 0.9)
        XCTAssertEqual(scroller.state, .scrolling, "a page may be slow"); XCTAssertGreaterThan(times.count, 3)
        time.pass(0.2)
        XCTAssertEqual(scroller.state, .ended); XCTAssertEqual(states, [.scrolling, .ended])
        let count = times.count
        scroller.pushed(.appended(added: 10))
        time.pass(3)
        XCTAssertEqual(times.count, count); XCTAssertEqual(scroller.state, .ended, "it stays ended")
    }

    /// The screen sends no picture of what does not change.
    func testNothingComingIsNothingMoving() {
        place.axis = .vertical
        begin()
        time.pass(0.8)
        XCTAssertEqual(scrolls.steps.count, 3); XCTAssertEqual(scroller.state, .scrolling)
        time.pass(0.4)
        XCTAssertEqual(scrolls.steps.count, 3); XCTAssertEqual(scroller.state, .ended)
    }

    /// However long it took, one step says nothing about the page.
    func testABusyMomentIsNotTheEnd() {
        place.axis = .vertical
        begin()
        time.stall(3)
        time.pass(0.04)
        XCTAssertEqual(scroller.state, .scrolling); XCTAssertEqual(scrolls.steps.count, 2)
    }

    func testMovingStartsTheCountAgain() {
        place.axis = .vertical
        begin()
        time.pass(0.8)
        XCTAssertEqual(scrolls.steps.count, 3)
        answer(.appended(added: 10))
        time.pass(0.9)
        XCTAssertEqual(scroller.state, .scrolling); XCTAssertEqual(scrolls.steps.count, 6)
        time.pass(0.3)
        XCTAssertEqual(scroller.state, .ended)
    }

    /// Something else in the area may change before the page has moved.
    func testAStepThatMovedAfterAllCounts() {
        place.axis = .vertical
        begin()
        time.pass(0.8)
        scroller.pushed(.noMotion)
        scroller.pushed(.appended(added: 10))
        scroller.pushed(.noMotion)
        time.pass(0.5)
        XCTAssertEqual(scroller.state, .scrolling)
    }

    // MARK: The way

    func testHorizontalAxisPostsHorizontalSteps() {
        begin()
        place.axis = .horizontal
        answer(.appended(added: 200))
        XCTAssertEqual(scrolls.steps, [Step(points: 120, axis: .vertical), Step(points: 75, axis: .horizontal)], "a quarter of the width")
    }

    /// A table that is only wide. Its axis is known a little after it moved.
    func testItTriesSidewaysBeforeItEnds() {
        begin()
        time.pass(1.08)
        XCTAssertEqual(scroller.state, .scrolling)
        XCTAssertEqual(scrolls.steps.map(\.axis), [.vertical, .vertical, .vertical, .horizontal])
        answer(.appended(added: 150))
        XCTAssertEqual(scrolls.steps.last, Step(points: 75, axis: .horizontal))
        time.pass(1.2)
        XCTAssertEqual(scroller.state, .ended); XCTAssertEqual(scrolls.steps.count, 7)
    }

    func testItTriesSidewaysOnce() {
        begin()
        time.pass(3)
        XCTAssertEqual(scrolls.steps.map(\.axis), [.vertical, .vertical, .vertical, .horizontal, .horizontal, .horizontal])
        XCTAssertEqual(scroller.state, .ended)
    }

    func testAPageThatMovedIsNotTriedSideways() {
        begin()
        answer(.appended(added: 240))
        time.pass(2)
        XCTAssertEqual(scroller.state, .ended); XCTAssertEqual(Set(scrolls.steps.map(\.axis)), [.vertical])
    }

    // MARK: Losing the place

    func testLostHalvesTheStepUntilItWentWellForAWhile() {
        begin()
        answer(.appended(added: 240))
        answer(.lost)
        answer(.lost)
        // Found again, a little further than it was.
        answer(.appended(added: 10))
        XCTAssertEqual(points, [120, 120, -60, -60, 60], "back until the place is found, then on")
        for _ in 0..<8 { answer(.appended(added: 120)) }
        XCTAssertEqual(points.suffix(9), Array(repeating: 60, count: 8) + [120], "not at once: it would be lost again")
    }

    /// Two losses, two times eight steps.
    func testTheStepGrowsAsItShrank() {
        begin()
        for _ in 0..<2 {
            answer(.lost)
            answer(.revisited)
        }
        XCTAssertEqual(points, [120, -60, 60, -30, 30])
        for _ in 0..<16 { answer(.appended(added: 60)) }
        XCTAssertEqual(points.suffix(17), Array(repeating: 30, count: 8) + Array(repeating: 60, count: 8) + [120])
    }

    func testWhatCannotBeLinedUpTurnsItRoundToo() {
        begin()
        answer(.ambiguous)
        // The same picture as when it was last placed.
        answer(.noMotion)
        XCTAssertEqual(points, [120, -60, 60])
    }

    /// A page that does not follow at once sends nothing new.
    func testNothingComingIsNotThePlace() {
        begin()
        answer(.lost)
        time.pass(0.36)
        XCTAssertEqual(points, [120, -60, -60])
    }

    func testItGoesBackNoFurtherThanTheAreaIsLong() {
        place.area.size.height = 480
        begin()
        while scroller.state == .scrolling, scrolls.steps.count < 50 { answer(.lost) }
        XCTAssertEqual(points, [120] + Array(repeating: -60, count: 8))
        XCTAssertEqual(scroller.state, .off, "the user may go on, it is not the end")
        time.pass(3)
        XCTAssertEqual(points.count, 9)

        // Nothing coming back is no end of the page either.
        states = []
        start()
        time.pass(0.32)
        answer(.lost)
        time.pass(5)
        XCTAssertEqual(points.suffix(9), [120] + Array(repeating: -60, count: 8)); XCTAssertEqual(states, [.scrolling, .off])
    }

    /// Something in the page cannot be placed, however slowly it comes.
    func testItGivesUpWhereItLosesThePlaceAgainAndAgain() {
        begin()
        while scroller.state == .scrolling, scrolls.steps.count < 50 { answer(points.last! > 0 ? .lost : .revisited) }
        XCTAssertEqual(points, [120, -60, 60, -30, 30, -16, 16]); XCTAssertEqual(scroller.state, .off)
    }

    /// The shortest step is no reason to stop while the capture grows.
    func testItGoesOnAsLongAsItGrows() {
        begin()
        for _ in 0..<6 {
            answer(.lost)
            answer(.revisited)
            answer(.appended(added: 30))
        }
        XCTAssertEqual(scroller.state, .scrolling); XCTAssertEqual(points.suffix(3), [-16, 16, 16])
    }

    // MARK: Stopping

    func testFullStopsIt() {
        begin()
        answer(.full)
        time.pass(3)
        XCTAssertEqual(scrolls.steps.count, 1); XCTAssertEqual(scroller.state, .off)
    }

    func testStoppingBeforeTheFirstStep() {
        start()
        scroller.stop()
        time.pass(1)
        XCTAssertTrue(scrolls.steps.isEmpty)
        // What the first start left waiting does not make the second faster.
        start()
        time.pass(0.1)
        scroller.stop()
        start()
        time.pass(0.28)
        XCTAssertTrue(scrolls.steps.isEmpty)
        time.pass(0.04)
        XCTAssertEqual(scrolls.steps.count, 1)
    }

    func testEveryCaptureBeginsAnew() {
        begin()
        answer(.lost)
        answer(.lost)
        scroller.stop()
        start()
        time.pass(0.32)
        XCTAssertEqual(points.last, 120)
    }

    // MARK: The event

    /// It is made here, and never sent.
    func testTheEventScrollsByPointsAndHoldsNoKeys() throws {
        let down = try XCTUnwrap(SystemScrolls.event(points: 120, axis: .vertical)), right = try XCTUnwrap(SystemScrolls.event(points: 75, axis: .horizontal))
        XCTAssertEqual(down.type, .scrollWheel); XCTAssertEqual(down.flags, [])
        XCTAssertEqual(down.getIntegerValueField(.scrollWheelEventIsContinuous), 1, "as a trackpad, not in lines")
        XCTAssertEqual(down.getIntegerValueField(.scrollWheelEventPointDeltaAxis1), -120); XCTAssertEqual(down.getIntegerValueField(.scrollWheelEventPointDeltaAxis2), 0)
        XCTAssertEqual(right.getIntegerValueField(.scrollWheelEventPointDeltaAxis1), 0); XCTAssertEqual(right.getIntegerValueField(.scrollWheelEventPointDeltaAxis2), -75)
    }
}

/// It scrolls a made-up page that the real stitcher puts together.
@MainActor
final class AutoScrolledPageTests: XCTestCase {
    /// Scrolls a page of `length` rows, of which 300 are visible, until it
    /// stops by itself. The page moves `factor` times as far as it is told.
    private func scroll(length: Int, factor: Int = 1, from start: Int = 0) async throws -> (rows: Int, state: AutoScroller.State, steps: [Int], isThePage: Bool) {
        let page = TestPage(width: 400, height: length), sources = FakeScrollingSources(), time = MadeUpTime(), scrolls = FakeScrolls()
        (sources.width, sources.height, sources.scale) = (400, 300, 1)
        let session = ScrollingSession(sources: sources, watch: FakeRecordingWatch())
        let scroller = AutoScroller(scrolls, place: { [unowned session] in
            .init(area: CGRect(x: 0, y: 0, width: 400, height: 300), isUnderPointer: true, axis: session.preview?.axis)
        }, now: { time.now }, later: { time.later($0, $1) })
        var heard = 0, sent = 1, top = start
        session.onPush = { push in
            heard += 1
            scroller.pushed(push)
        }
        scrolls.onStep = { step in
            let old = top
            if step.axis == .vertical { top = min(max(top + step.points * factor, 0), length - 300) }
            // The screen sends nothing when nothing changed.
            guard top != old, let frame = try? page.frame(at: top, height: 300) else { return }
            sent += 1
            sources.frames.onVideo?(frame)
        }
        let task = Task { try await session.capture(CGRect(x: 0, y: 0, width: 400, height: 300), on: 1) }
        await eventually("it never started") { session.state == .capturing }
        scroller.start()
        sources.frames.onVideo?(try page.frame(at: start, height: 300))
        await eventually("no first picture") { heard == 1 }
        for _ in 0..<5000 where scroller.state == .scrolling {
            time.pass(0.02)
            await eventually("a picture was not placed") { heard == sent }
        }
        session.done()
        let result = try await task.value
        let image = try XCTUnwrap(result?.image)
        let whole = page.rgba[(start * 400 * 4)..<((start + image.height) * 400 * 4)]
        return (image.height, scroller.state, scrolls.steps.map(\.points), try rawBytes(of: image) == Array(whole))
    }

    func testAPageIsCapturedToItsEnd() async throws {
        let result = try await scroll(length: 2400)
        XCTAssertEqual(result.rows, 2400); XCTAssertEqual(result.state, .ended); XCTAssertTrue(result.isThePage)
        XCTAssertEqual(result.steps.count, 28 + 3, "75 at a time, and three that did nothing")
    }

    func testAPageIsCapturedFromWhereItWas() async throws {
        let result = try await scroll(length: 1500, from: 400)
        XCTAssertEqual(result.rows, 1100); XCTAssertEqual(result.state, .ended); XCTAssertTrue(result.isThePage)
    }

    /// Six quarters of the area at a time: what follows a step has nothing in
    /// common with what was before it.
    func testAPageThatMovesTooFarIsCapturedWholeToo() async throws {
        let result = try await scroll(length: 1800, factor: 6)
        XCTAssertEqual(result.rows, 1800); XCTAssertEqual(result.state, .ended); XCTAssertTrue(result.isThePage)
        XCTAssertTrue(result.steps.contains { $0 < 0 })
        XCTAssertLessThan(result.steps.count, 40, "it learns how far it may go")
    }

    func testWhatDoesNotScrollEndsAsItIs() async throws {
        let result = try await scroll(length: 300)
        XCTAssertEqual(result.rows, 300); XCTAssertEqual(result.state, .ended); XCTAssertEqual(result.steps.count, 6)
    }
}
