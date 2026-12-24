import AppKit
import XCTest
@testable import NotBoringScreenshot

/// Renders of the Trim window's bars, for a look by eye. Skipped unless
/// NBS_SNAPSHOT_DIR is set. The movie itself cannot be drawn into a bitmap.
@MainActor
final class TrimWindowSnapshotTests: XCTestCase {
    func testRenderTheWindow() async throws {
        guard let path = ProcessInfo.processInfo.environment["NBS_SNAPSHOT_DIR"] else { throw XCTSkip("NBS_SNAPSHOT_DIR is not set") }
        let folder = try makeTempFolder("TrimWindowSnapshots")
        Glass.usesSystemMaterials = false
        defer {
            Glass.usesSystemMaterials = true
            try? FileManager.default.removeItem(at: folder)
        }
        let url = folder.appendingPathComponent("movie.mp4"), tones: [TestMedia.Tone] = [.warm, .cool, .grey]
        try await TestMedia.film(to: url, (0..<30).map { (Double($0) / 10, tones[$0 / 3 % 3]) }, seconds: 3, sounds: [.computer: [(0, 0.5)]])
        let capture = Capture(id: UUID(), fileURL: url, pixelSize: CGSize(width: 320, height: 180), scale: 1, kind: .recording, screenRect: nil,
                              displayID: 1, createdAt: Date(), media: .video, duration: 3)
        for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let controller = try await TrimWindowController(capture: capture, host: nil, screens: [CGRect(x: 0, y: 0, width: 900, height: 640)])
            let window = try XCTUnwrap(controller.window), content = try XCTUnwrap(window.contentView)
            window.appearance = NSAppearance(named: appearance)
            for _ in 0..<400 where !controller.strip.pictures.allSatisfy({ $0 != nil }) { try await Task.sleep(for: .milliseconds(5)) }
            func render(_ state: String) throws {
                content.layoutSubtreeIfNeeded()
                let rep = try XCTUnwrap(content.bitmapImageRepForCachingDisplay(in: content.bounds))
                content.cacheDisplay(in: content.bounds, to: rep)
                try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: path).appendingPathComponent("trim-\(state)-\(name).png"))
            }
            try render("whole")
            controller.trim(.start, to: 0.8); controller.trim(.end, to: 2.1); controller.scrub(to: 1.5)
            try render("trimmed")
            controller.export = { _, _, _, _, progress in
                progress(0.42)
                try await Task.sleep(for: .seconds(20))
            }
            controller.done(nil)
            for _ in 0..<400 where controller.topBar.timeText != "Trimming… 42%" { try await Task.sleep(for: .milliseconds(5)) }
            try render("writing")
            controller.discard()
            await controller.finish()
        }
    }
}
