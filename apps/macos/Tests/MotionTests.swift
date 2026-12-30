import XCTest
@testable import NotBoringScreenshot

/// One duration and one curve for every animation, and named paces for the
/// few that have their own.
final class MotionTests: XCTestCase {
    func testTheUsualAnimationIsFourHundredMillisecondsEaseOut() {
        XCTAssertEqual(Motion.duration, 0.4)
        var a: [Float] = [0, 0], b: [Float] = [0, 0], want1: [Float] = [0, 0], want2: [Float] = [0, 0]
        Motion.timing.getControlPoint(at: 1, values: &a)
        Motion.timing.getControlPoint(at: 2, values: &b)
        let easeOut = CAMediaTimingFunction(name: .easeOut)
        easeOut.getControlPoint(at: 1, values: &want1)
        easeOut.getControlPoint(at: 2, values: &want2)
        XCTAssertEqual(a, want1)
        XCTAssertEqual(b, want2)
    }

    func testAPacesCurveAndTime() {
        var first: [Float] = [0, 0], standard: [Float] = [0, 0]
        Motion.Pace.standard.timing.getControlPoint(at: 2, values: &first)
        Motion.timing.getControlPoint(at: 2, values: &standard)
        XCTAssertEqual(first, standard, "the usual pace is the app's motion")
        XCTAssertEqual(Motion.Pace.standard.duration, Motion.duration)
        XCTAssertEqual(Motion.Pace.hover.duration, 0.2)
        XCTAssertEqual(Motion.Pace.leaveFade.duration, Motion.Pace.leave.duration)
        XCTAssertEqual(Motion.Pace.leave.currentDuration, Motion.reducesMotion ? 0 : Motion.Pace.leave.duration)
    }

    func testASettlingCardGoesPastItsPlaceAndComesBack() {
        for (pace, least, limit) in [(Motion.Pace.settle, 1.01, 1.05), (.arrive, 1.05, 1.12)] {
            let steps = stride(from: 0.0, through: 1, by: 0.01).map(pace.progress)
            XCTAssertEqual(steps.first, 0); XCTAssertEqual(steps.last, 1)
            let most = steps.max() ?? 0
            XCTAssertGreaterThan(most, least); XCTAssertLessThan(most, limit, "only a little")
        }
        // Straight on its way out, and never past its end.
        let leaving = stride(from: 0.0, through: 1, by: 0.01).map(Motion.Pace.leave.progress)
        XCTAssertEqual(leaving, leaving.sorted()); XCTAssertEqual(leaving.max(), 1)
        XCTAssertEqual(Motion.Pace.leaveFade.progress(at: 0.3), 0.3, accuracy: 0.001)
    }

    @MainActor
    func testAWindowThatIsNotOnScreenIsThereAtOnce() {
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 10, height: 10), styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        var arrived = false
        WindowSlide.move(window, to: CGPoint(x: 50, y: 60), at: .settle) { arrived = true }
        XCTAssertEqual(window.frame.origin, CGPoint(x: 50, y: 60)); XCTAssertTrue(arrived)
        XCTAssertNil(WindowSlide.target(of: window))
    }

    /// No view sets a duration of its own: animations go through `Motion`.
    func testNoSourceFileAnimatesOnItsOwn() throws {
        let sources = try XCTUnwrap(Bundle(for: Self.self).resourceURL).appendingPathComponent("Sources")
        let files = try XCTUnwrap(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
        var names: Set<String> = []
        for case let url as URL in files where url.pathExtension == "swift" {
            names.insert(url.lastPathComponent)
            guard url.lastPathComponent != "Motion.swift" else { continue }
            let text = try String(contentsOf: url, encoding: .utf8)
            for banned in ["NSAnimationContext", "CABasicAnimation", "CATransition", "withAnimation(", ".animation(", "setAnimationDuration"] {
                XCTAssertFalse(text.contains(banned), "\(url.lastPathComponent) uses \(banned); use Motion")
            }
        }
        XCTAssertGreaterThan(names.count, 100, "the app's source is in the test bundle")
        XCTAssertTrue(names.isSuperset(of: ["Motion.swift", "AppDelegate.swift", "EditorTopBar.swift", "WelcomeStep.swift"]))
    }
}
