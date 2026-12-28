import AppKit
import UniformTypeIdentifiers
import XCTest
@testable import NotBoringScreenshot

/// Renders the Capture History window to PNGs. Skipped unless
/// `NBS_SNAPSHOT_DIR` is set.
@MainActor
final class HistorySnapshotTests: XCTestCase {
    private func picture(_ size: CGSize, tone: CGFloat) -> CGImage {
        let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(srgbRed: tone, green: 0.6, blue: 1 - tone, alpha: 1))
        context.fill(CGRect(origin: .zero, size: size))
        context.setFillColor(CGColor(gray: 1, alpha: 0.9))
        context.fill(CGRect(x: size.width * 0.2, y: size.height * 0.3, width: size.width * 0.6, height: size.height * 0.4))
        return context.makeImage()!
    }

    private func recordMovie(in history: HistoryStore, folder: URL, media: MediaType, ago: TimeInterval) async throws {
        let id = UUID(), size = CGSize(width: 1280, height: 720), file = folder.appendingPathComponent("\(id).\(media.fileExtension)")
        if media == .gif {
            try TestMedia.writeGIF(to: file, tones: [.cool, .warm], width: 1280, height: 720)
        } else {
            try await TestMedia.writeMovie(to: file, tones: [.warm, .cool], width: 1280, height: 720)
        }
        history.record(Capture(id: id, fileURL: file, pixelSize: size, scale: 2, kind: .recording, screenRect: nil, displayID: 1,
                               createdAt: Date(timeIntervalSinceNow: -ago), savedURL: nil, media: media, duration: 65))
    }

    func testRenderTheHistoryWindow() async throws {
        guard let path = ProcessInfo.processInfo.environment["NBS_SNAPSHOT_DIR"] else { throw XCTSkip("NBS_SNAPSHOT_DIR is not set") }
        let sizes = [CGSize(width: 1440, height: 900), CGSize(width: 300, height: 900), CGSize(width: 1600, height: 200), CGSize(width: 80, height: 40)]
        for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            for (name, count, retention) in [("empty", 0, HistoryRetention.week1), ("off", 0, .never), ("few", 4, .week1), ("many", 40, .week1),
                                             ("recordings", 6, .week1)] {
                let tmp = try makeTempFolder("HistorySnapshotTests")
                defer { try? FileManager.default.removeItem(at: tmp) }
                let history = HistoryStore(root: tmp.appendingPathComponent("History"), retention: { retention })
                for i in 0..<count {
                    if name == "recordings", i % 2 == 0 {
                        try await recordMovie(in: history, folder: tmp, media: i == 4 ? .gif : .video, ago: Double(i) * 9000)
                        continue
                    }
                    let size = sizes[i % sizes.count], id = UUID(), file = tmp.appendingPathComponent("\(id).png")
                    try ImageFileWriter.writePNG(picture(size, tone: CGFloat(i % 7) / 7), scale: 2, to: file)
                    history.record(Capture(id: id, fileURL: file, pixelSize: size, scale: 2, kind: .area, screenRect: nil, displayID: 1,
                                           createdAt: Date(timeIntervalSinceNow: -Double(i) * 9000), savedURL: nil), sourceApp: "com.apple.finder")
                }
                Glass.usesSystemMaterials = false
                defer { Glass.usesSystemMaterials = true }
                let controller = HistoryWindowController(history: history, isOff: { retention == .never }, perform: { _, _ in }, openSettings: {})
                controller.appIcon = { _ in NSWorkspace.shared.icon(for: .application) }
                defer { controller.close() }
                let window = try XCTUnwrap(controller.window)
                window.appearance = NSAppearance(named: appearance)
                controller.show()
                window.setFrame(CGRect(x: 0, y: 0, width: 1200, height: 300), display: false)
                let view = try XCTUnwrap(window.contentView)
                view.layoutSubtreeIfNeeded()
                for entry in history.entries { _ = await controller.thumbnail(for: entry.id) }
                try await Task.sleep(for: .milliseconds(100))
                controller.reload()
                view.layoutSubtreeIfNeeded()
                let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
                view.cacheDisplay(in: view.bounds, to: rep)
                try XCTUnwrap(rep.representation(using: .png, properties: [:]))
                    .write(to: URL(fileURLWithPath: path).appendingPathComponent("history-\(name)-\(suffix).png"))
            }
        }
    }
}
