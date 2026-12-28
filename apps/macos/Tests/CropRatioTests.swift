import XCTest
@testable import NotBoringScreenshot

@MainActor
final class CropRatioTests: XCTestCase {
    func testTheCropMenuOffersFiveByFour() {
        let entry = EditorTopBar.cropAspects.first { $0.title == "5:4" }
        XCTAssertEqual(entry?.choice, .ratio(5, 4))
        XCTAssertTrue(AspectLock.allCases.contains { $0.title == "5:4" }, "All-In-One offers it too")
    }
}
