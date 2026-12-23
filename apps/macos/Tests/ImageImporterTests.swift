import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import NotBoringScreenshot

final class ImageImporterTests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws {
        dir = try makeTempFolder("ImageImporterTests")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    private func writeJPEG(dpi: Double) throws -> URL {
        let url = dir.appendingPathComponent("photo.jpg")
        let dest = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, makeTestImage(width: 40, height: 30),
                                   [kCGImagePropertyDPIWidth: dpi, kCGImagePropertyDPIHeight: dpi] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        return url
    }

    func testImportCopiesIntoTheStoreAsPNGAndReadsTheScale() throws {
        let source = try writeJPEG(dpi: 144)
        let store = CaptureStore(root: dir.appendingPathComponent("Captures"))
        let capture = try ImageImporter.importImage(at: source, into: store, displayID: 1)
        XCTAssertEqual(capture.fileURL.deletingLastPathComponent().standardizedFileURL, store.root.standardizedFileURL)
        XCTAssertEqual(capture.fileURL.pathExtension, "png")
        XCTAssertEqual(capture.pixelSize, CGSize(width: 40, height: 30))
        XCTAssertEqual(capture.scale, 2)
        XCTAssertEqual(capture.kind, .imported)
        XCTAssertNil(capture.screenRect)
        let src = try XCTUnwrap(CGImageSourceCreateWithURL(capture.fileURL as CFURL, nil))
        XCTAssertEqual(CGImageSourceGetType(src) as String?, UTType.png.identifier)
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path), "the original is left alone")
    }

    func testAVeryHighResolutionImportIsCappedAtTheLargestEditorScale() throws {
        let capture = try ImageImporter.importImage(at: try writeJPEG(dpi: 1200), into: CaptureStore(root: dir), displayID: 1)
        XCTAssertEqual(capture.scale, 8)
    }

    func testSeventyTwoDPIIsScaleOne() throws {
        let capture = try ImageImporter.importImage(at: try writeJPEG(dpi: 72), into: CaptureStore(root: dir), displayID: 1)
        XCTAssertEqual(capture.scale, 1)
    }

    func testANonImageThrows() throws {
        let url = dir.appendingPathComponent("notes.png")
        try Data("hello".utf8).write(to: url)
        XCTAssertThrowsError(try ImageImporter.importImage(at: url, into: CaptureStore(root: dir), displayID: 1))
    }
}
