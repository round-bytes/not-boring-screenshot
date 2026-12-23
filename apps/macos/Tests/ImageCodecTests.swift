import XCTest
@testable import NotBoringScreenshot

final class ImageCodecTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = try makeTempFolder("codec")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    /// A Display P3 image with varied opaque pixels, written at 144 dpi.
    private func writeP3PNG(width: Int = 40, height: Int = 30) throws -> URL {
        let space = CGColorSpace(name: CGColorSpace.displayP3)!
        let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        for y in 0..<height {
            for x in 0..<width {
                ctx.setFillColor(CGColor(colorSpace: space, components: [CGFloat(x) / CGFloat(width), CGFloat(y) / CGFloat(height), 0.4, 1])!)
                ctx.fill(CGRect(x: x, y: y, width: 1, height: 1))
            }
        }
        let url = folder.appendingPathComponent("p3.png")
        try ImageFileWriter.writePNG(ctx.makeImage()!, scale: 2, to: url)
        return url
    }

    /// A 1200 dpi scan would be a 17x image; the core refuses a scale above
    /// 8, so it opens as 8x rather than not at all.
    func testAVeryHighResolutionImageOpensAtTheLargestScale() throws {
        let url = folder.appendingPathComponent("scan.png")
        try ImageFileWriter.writePNG(makeTestImage(width: 40, height: 30), scale: 1200.0 / 72, to: url)
        let decoded = try ImageCodec.decode(url: url)
        XCTAssertEqual(decoded.scale, 8)
        XCTAssertNoThrow(try Editor(baseRgba: decoded.rgba, width: 40, height: 30, scale: Float(decoded.scale)))
        XCTAssertEqual(ImageCodec.scale(dpi: 72), 1)
        XCTAssertEqual(ImageCodec.scale(dpi: 144), 2)
        XCTAssertEqual(ImageCodec.scale(dpi: 10), 1)
        XCTAssertEqual(ImageCodec.scale(dpi: .infinity), 1)
        XCTAssertEqual(ImageCodec.clampScale(.nan), 1)
    }

    func testDecodeEncodeRoundTripKeepsPixelsColourSpaceAndScale() throws {
        let decoded = try ImageCodec.decode(url: writeP3PNG())
        XCTAssertEqual(decoded.width, 40)
        XCTAssertEqual(decoded.height, 30)
        XCTAssertEqual(decoded.rgba.count, 40 * 30 * 4)
        XCTAssertEqual(decoded.scale, 2)
        XCTAssertEqual(decoded.colorSpace.name, CGColorSpace.displayP3)
        let url = folder.appendingPathComponent("again.png")
        try ImageCodec.encodePNG(rgba: decoded.rgba, width: decoded.width, height: decoded.height,
                                 colorSpace: decoded.colorSpace, scale: decoded.scale, to: url)
        let again = try ImageCodec.decode(url: url)
        XCTAssertEqual(again.scale, 2)
        XCTAssertEqual(again.colorSpace.name, CGColorSpace.displayP3)
        XCTAssertEqual(again.rgba, decoded.rgba)
    }

    func testGreyscaleImagesDecodeAsRGB() throws {
        let ctx = CGContext(data: nil, width: 8, height: 4, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
        ctx.setFillColor(gray: 0.5, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: 8, height: 4))
        let url = folder.appendingPathComponent("grey.png")
        try ImageFileWriter.writePNG(ctx.makeImage()!, scale: 1, to: url)
        let decoded = try ImageCodec.decode(url: url)
        XCTAssertEqual(decoded.rgba.count, 8 * 4 * 4)
        XCTAssertEqual(decoded.colorSpace.model, .rgb)
        XCTAssertEqual(decoded.rgba[3], 255)
    }

    func testUnreadableFileThrows() throws {
        let url = folder.appendingPathComponent("junk.png")
        try Data("not an image".utf8).write(to: url)
        XCTAssertThrowsError(try ImageCodec.decode(url: url))
    }
}
