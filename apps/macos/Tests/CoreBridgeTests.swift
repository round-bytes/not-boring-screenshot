import XCTest
@testable import Openshot

final class CoreBridgeTests: XCTestCase {
    func testCoreVersionComesFromRust() {
        XCTAssertEqual(CoreBridge.version, "0.1.0")
    }
}
