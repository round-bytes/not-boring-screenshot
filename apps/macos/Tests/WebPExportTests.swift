import AppKit
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import NotBoringScreenshot

/// WebP files are written by the core and read here by the system's decoder.
final class WebPExportTests: XCTestCase {
    private func picture(width: Int, height: Int, color: CGColor) throws -> CGImage {
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpace(name: CGColorSpace.displayP3)!,
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(color)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return try XCTUnwrap(context.makeImage())
    }

    private func read(_ data: Data) throws -> (image: CGImage, properties: [CFString: Any], type: String) {
        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        return (try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil)),
                CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:],
                try XCTUnwrap(CGImageSourceGetType(source) as String?))
    }

    func testTheSystemReadsItWithItsSizeProfileAndScale() throws {
        let p3 = CGColorSpace(name: CGColorSpace.displayP3)!
        let red = try XCTUnwrap(CGColor(colorSpace: p3, components: [1, 0, 0, 1]))
        let file = try read(try ExportFormat.encode(picture(width: 40, height: 24, color: red), scale: 2, as: .webp))
        XCTAssertEqual(file.type, UTType.webP.identifier)
        XCTAssertEqual(file.image.width, 40)
        XCTAssertEqual(file.image.height, 24)
        XCTAssertEqual(file.image.colorSpace?.copyICCData() as Data?, p3.copyICCData() as Data?)
        XCTAssertEqual(file.properties[kCGImagePropertyDPIWidth] as? Double, 144)
    }

    func testTransparencyIsKept() throws {
        let file = try read(try ExportFormat.encode(picture(width: 8, height: 8, color: CGColor(gray: 0, alpha: 0)),
                                                    scale: 1, as: .webp))
        let pixel = try XCTUnwrap(NSBitmapImageRep(cgImage: file.image).colorAt(x: 2, y: 2))
        XCTAssertEqual(pixel.alphaComponent, 0)
    }

    func testAPictureTooTallForWebPSaysSo() throws {
        let tall = try picture(width: 2, height: 16_384, color: CGColor(gray: 1, alpha: 1))
        XCTAssertThrowsError(try ExportFormat.encode(tall, scale: 1, as: .webp))
    }
}
