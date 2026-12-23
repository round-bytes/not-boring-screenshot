import ImageIO
import XCTest
@testable import NotBoringScreenshot

final class ImageFileWriterTests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("ImageFileWriterTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    /// 200x100 in Display P3, solid (R 200, G 40, B 90), opaque.
    private func makeImage() -> CGImage {
        let space = CGColorSpace(name: CGColorSpace.displayP3)!
        let ctx = CGContext(data: nil, width: 200, height: 100, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(colorSpace: space, components: [200 / 255.0, 40 / 255.0, 90 / 255.0, 1])!)
        ctx.fill(CGRect(x: 0, y: 0, width: 200, height: 100))
        return ctx.makeImage()!
    }

    private func readBack(_ url: URL) throws -> (props: [CFString: Any], image: CGImage) {
        let src = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        let props = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any])
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(src, 0, nil))
        return (props, image)
    }

    /// The first pixel's RGBA bytes, drawn without colour conversion.
    private func firstPixel(_ image: CGImage) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: 4)
        let ctx = CGContext(data: &bytes, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                            space: image.colorSpace!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return bytes
    }

    func testWritesRetinaDPIAndKeepsColorSpaceAndPixels() throws {
        let url = dir.appendingPathComponent("a.png")
        try ImageFileWriter.writePNG(makeImage(), scale: 2, to: url)
        let (props, readBack) = try readBack(url)
        XCTAssertEqual(props[kCGImagePropertyDPIWidth] as? Double, 144)
        XCTAssertEqual(props[kCGImagePropertyPixelWidth] as? Int, 200)
        XCTAssertEqual(readBack.colorSpace?.name, CGColorSpace.displayP3)
        XCTAssertEqual(firstPixel(readBack), [200, 40, 90, 255])
    }

    func testScaleOneWrites72DPI() throws {
        let url = dir.appendingPathComponent("b.png")
        try ImageFileWriter.writePNG(makeImage(), scale: 1, to: url)
        let (props, _) = try readBack(url)
        XCTAssertEqual(props[kCGImagePropertyDPIWidth] as? Double, 72)
    }

    func testUnwritableDestinationThrows() {
        XCTAssertThrowsError(try ImageFileWriter.writePNG(makeImage(), scale: 1, to: URL(fileURLWithPath: "/nonexistent/nbs/c.png")))
    }
}
