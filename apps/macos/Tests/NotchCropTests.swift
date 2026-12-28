import CoreGraphics
import XCTest
@testable import NotBoringScreenshot

final class NotchCropTests: XCTestCase {
    /// 40 × 30 pixels: the top `black` rows black, the rest white.
    private func picture(black: Int, speck: Bool = false) throws -> CapturedImage {
        let context = try XCTUnwrap(CGContext(data: nil, width: 40, height: 30, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 40, height: 30))
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 30 - black, width: 40, height: black))     // the origin is at the bottom
        if speck {
            context.setFillColor(CGColor(gray: 1, alpha: 1))
            context.fill(CGRect(x: 20, y: 28, width: 1, height: 1))
        }
        return CapturedImage(image: try XCTUnwrap(context.makeImage()), scale: 2)
    }

    func testABlackStripBesideTheCameraIsCutOff() throws {
        let cut = NotchCrop.apply(try picture(black: 10), inset: 5)
        XCTAssertEqual(cut.image.height, 20)
        XCTAssertEqual(cut.image.width, 40)
        XCTAssertEqual(cut.scale, 2)
    }

    func testAStripWithAnythingInItStays() throws {
        XCTAssertEqual(NotchCrop.apply(try picture(black: 10, speck: true), inset: 5).image.height, 30, "the menu bar")
        XCTAssertEqual(NotchCrop.apply(try picture(black: 6), inset: 5).image.height, 30, "less than the whole strip")
    }

    func testADisplayWithoutACameraHousingIsLeftAlone() throws {
        XCTAssertEqual(NotchCrop.apply(try picture(black: 10), inset: 0).image.height, 30)
    }
}
