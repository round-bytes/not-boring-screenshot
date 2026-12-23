import XCTest
@testable import NotBoringScreenshot

final class GeometryTests: XCTestCase {
    func testFlipsYWithinPrimaryScreen() {       // screen 1440x900 at origin, AppKit bottom-left
        let r = Geometry.displayLocalRect(fromGlobal: CGRect(x: 100, y: 700, width: 200, height: 100),
                                          screenFrame: CGRect(x: 0, y: 0, width: 1440, height: 900))
        XCTAssertEqual(r, CGRect(x: 100, y: 100, width: 200, height: 100))
    }

    func testScreenLeftOfAndAbovePrimary() {     // secondary 1920x1080 at (-1920, 300)
        let r = Geometry.displayLocalRect(fromGlobal: CGRect(x: -1900, y: 1300, width: 50, height: 40),
                                          screenFrame: CGRect(x: -1920, y: 300, width: 1920, height: 1080))
        XCTAssertEqual(r, CGRect(x: 20, y: 40, width: 50, height: 40))
    }

    func testCGToAppKit() {                       // CG is top-left of the primary, primary height 900
        XCTAssertEqual(Geometry.appKitRect(fromCG: CGRect(x: 10, y: 20, width: 300, height: 200), primaryScreenHeight: 900),
                       CGRect(x: 10, y: 680, width: 300, height: 200))
    }

    func testPixelSizeRounds() {
        XCTAssertEqual(Geometry.pixelSize(points: CGSize(width: 100.4, height: 50.5), scale: 2).width, 201)
        XCTAssertEqual(Geometry.pixelSize(points: CGSize(width: 100.4, height: 50.5), scale: 2).height, 101)
        XCTAssertEqual(Geometry.pixelSize(points: CGSize(width: 0.2, height: 0.2), scale: 1).width, 1)   // never zero
    }
}
