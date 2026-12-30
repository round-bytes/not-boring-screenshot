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
        Glass.usesSystemMaterials = ScreenPhoto.isOn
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
                let rep = try ScreenPhoto.picture(of: content)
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
            for _ in 0..<400 where controller.bottomBar.statusText != "Trimming… 42%" { try await Task.sleep(for: .milliseconds(5)) }
            try render("writing")
            controller.discard()
            await controller.finish()
        }
    }

    /// The window with its Style panel open, on the real screen only.
    func testRenderTheStylePanel() async throws {
        guard ScreenPhoto.isOn, let path = ProcessInfo.processInfo.environment["NBS_SNAPSHOT_DIR"] else { throw XCTSkip("photographed on the screen only") }
        let folder = try makeTempFolder("TrimWindowSnapshots")
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("movie.mp4"), size = CGSize(width: 1280, height: 720), tones: [TestMedia.Tone] = [.cool, .grey]
        try await TestMedia.film(to: url, (0..<30).map { (Double($0) / 10, tones[$0 / 5 % 2]) }, seconds: 3, sounds: [.computer: [(0, 0.5)]], size: size)
        let capture = Capture(id: UUID(), fileURL: url, pixelSize: size, scale: 1, kind: .recording, screenRect: nil,
                              displayID: 1, createdAt: Date(), media: .video, duration: 3)
        let controller = try await TrimWindowController(capture: capture, host: nil, screens: [CGRect(x: 100, y: 60, width: 1100, height: 780)])
        let window = try XCTUnwrap(controller.window)
        window.appearance = NSAppearance(named: .darkAqua)
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        for _ in 0..<400 where !controller.strip.pictures.allSatisfy({ $0 != nil }) { try await Task.sleep(for: .milliseconds(5)) }
        controller.styleModel.setWidth(800)
        controller.styleModel.setVolume(1.5)
        controller.bottomBar.styleButton.onPress?()
        try await Task.sleep(for: .seconds(1))
        let shown = NSApp.windows.filter { $0.isVisible && $0.windowNumber > 0 && $0 !== window && $0.frame.intersects(window.frame) }
        let area = shown.reduce(window.frame) { $0.union($1.frame) }
        let rep = try ScreenPhoto.photograph([window] + shown, in: area)
        try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: path).appendingPathComponent("trim-style-dark.png"))
        controller.bottomBar.styleButton.onPress?()
        controller.addZoom(at: 0.2)
        controller.styleModel.trimZoom(0, .end, to: 1.4)
        controller.styleModel.changeZoom(0) { $0.spot = CGPoint(x: 0.7, y: 0.6) }
        controller.addZoom(at: 1.8)
        try await Task.sleep(for: .seconds(1))
        let zoomed = NSApp.windows.filter { $0.isVisible && $0.windowNumber > 0 && $0 !== window && $0.frame.intersects(window.frame) }
        let picture = try ScreenPhoto.photograph([window] + zoomed, in: zoomed.reduce(window.frame) { $0.union($1.frame) })
        try XCTUnwrap(picture.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: path).appendingPathComponent("trim-zoom-dark.png"))
        controller.discard()
        window.orderOut(nil)
    }
}
