import XCTest
@testable import NotBoringScreenshot

/// One duration and one curve for every animation.
final class MotionTests: XCTestCase {
    func testEveryAnimationIsFourHundredMillisecondsEaseOut() {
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
