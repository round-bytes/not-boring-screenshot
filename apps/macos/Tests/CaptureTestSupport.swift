import AppKit
import XCTest
@testable import NotBoringScreenshot

/// A solid 20x10 test image.
func makeTestImage(width: Int = 20, height: Int = 10) -> CGImage {
    let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setFillColor(CGColor(red: 0.1, green: 0.5, blue: 0.9, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
    return ctx.makeImage()!
}

/// A pasteboard nobody else uses; released in tearDown.
func makeTestPasteboard() -> NSPasteboard {
    NSPasteboard(name: NSPasteboard.Name("nbs-tests-\(UUID().uuidString)"))
}

func makeTempFolder(_ label: String) throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(label)-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

final class FakeSavePanel: SavePanelPresenting {
    var url: URL?
    private(set) var askCount = 0
    private(set) var suggestedNames: [String] = []
    func chooseURL(suggestedName: String) -> URL? {
        askCount += 1
        suggestedNames.append(suggestedName)
        return url
    }
}
