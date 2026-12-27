import XCTest
@testable import NotBoringScreenshot

/// The quick-access card for captures of different shapes.
@MainActor
final class CardSnapshotTests: XCTestCase {
    /// A stand-in capture: bands of colour with a frame, so stretching or
    /// cropping would show.
    private func sample(_ size: CGSize) -> NSImage {
        let image = NSImage(size: size, flipped: false) { rect in
            let colors: [NSColor] = [.systemTeal, .systemIndigo, .systemOrange, .white]
            for (index, color) in colors.enumerated() {
                color.setFill()
                NSRect(x: rect.width * CGFloat(index) / 4, y: 0, width: rect.width / 4 + 1, height: rect.height).fill()
            }
            NSColor.black.setStroke()
            let frame = NSBezierPath(rect: rect.insetBy(dx: 2, dy: 2))
            frame.lineWidth = 4
            frame.stroke()
            NSBezierPath(ovalIn: NSRect(x: rect.midX - rect.height / 4, y: rect.height / 4, width: rect.height / 2, height: rect.height / 2)).stroke()
            return true
        }
        return image
    }

    private func card(_ captureSize: CGSize, media: MediaType = .image, duration: TimeInterval? = nil) -> ThumbnailView {
        let view = ThumbnailView(captureID: UUID(), image: sample(captureSize), size: OverlayLayout.cardSize, showsUpload: false, media: media,
                                 duration: duration)
        view.layoutSubtreeIfNeeded()
        return view
    }

    func testCardKeepsItsSizeAndFitsTheCapture() {
        for size in [CGSize(width: 1440, height: 900), CGSize(width: 300, height: 1200), CGSize(width: 60, height: 40), CGSize(width: 2000, height: 200)] {
            let view = card(size)
            XCTAssertEqual(view.frame.size, OverlayLayout.cardSize)
            XCTAssertEqual(view.imageFrame, OverlayLayout.imageFrame(for: size), "capture \(size)")
            XCTAssertTrue(view.bounds.contains(view.imageFrame))
            // Never stretched: the fitted frame keeps the capture's shape.
            XCTAssertEqual(view.imageFrame.width / view.imageFrame.height, size.width / size.height, accuracy: 0.01)
        }
    }

    func testBackdropCoversTheWholeCard() throws {
        let cg = try XCTUnwrap(sample(CGSize(width: 300, height: 1200)).cgImage(forProposedRect: nil, context: nil, hints: nil))
        let backdrop = try XCTUnwrap(CardBackdrop.image(from: cg, card: OverlayLayout.cardSize, scale: 2))
        XCTAssertEqual(backdrop.width, Int(OverlayLayout.cardSize.width * 2))
        XCTAssertEqual(backdrop.height, Int(OverlayLayout.cardSize.height * 2))
    }

    func testRenderTheCards() throws {
        guard let dir = ProcessInfo.processInfo.environment["NBS_SNAPSHOT_DIR"] else {
            throw XCTSkip("set NBS_SNAPSHOT_DIR to write the card renders")
        }
        let wide = CGSize(width: 1440, height: 900), strip = CGSize(width: 2000, height: 200)
        let shapes: [(String, CGSize, MediaType)] = [
            ("wide", wide, .image), ("tall", CGSize(width: 300, height: 1200), .image), ("tiny", CGSize(width: 60, height: 40), .image),
            ("strip", strip, .image), ("recording", wide, .video), ("recording-strip", strip, .video), ("gif", wide, .gif),
            ("making", wide, .video), ("making-strip", strip, .video),
        ]
        for (name, size, media) in shapes {
            let view = card(size, media: media, duration: media == .video ? 65 : nil)
            let window = NSWindow(contentRect: CGRect(origin: CGPoint(x: -4000, y: -4000), size: view.frame.size),
                                  styleMask: .borderless, backing: .buffered, defer: false)
            window.contentView = view
            view.layoutSubtreeIfNeeded()
            view.displayIfNeeded()
            for hovered in [false, true] {
                view.setStatus(name.hasPrefix("making") ? .making(0.4) : .idle)
                view.showHoverForSnapshot(hovered)
                view.displayIfNeeded()
                let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
                view.cacheDisplay(in: view.bounds, to: rep)
                let data = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
                try data.write(to: URL(fileURLWithPath: dir).appendingPathComponent("card-\(name)\(hovered ? "-hover" : "").png"))
            }
        }
    }

    /// A card in each status of an upload, in light and dark appearance.
    func testRenderTheUploadCards() throws {
        guard let dir = ProcessInfo.processInfo.environment["NBS_SNAPSHOT_DIR"] else {
            throw XCTSkip("set NBS_SNAPSHOT_DIR to write the card renders")
        }
        let statuses: [(String, CardStatus, MediaType)] = [
            ("idle", .idle, .image),
            ("uploading", .uploading(0.4), .image),
            ("uploading-start", .uploading(0.02), .image),
            ("uploading-recording", .uploading(0.4), .video),
            ("done", .done(link: "https://example.com/s/one", isPublic: true), .image),
            ("done-private", .done(link: "https://example.com/s/one", isPublic: false), .image),
            ("failed", .failed("No connection. Try again."), .image),
            ("failed-long", .failed("This server does not take this kind of file."), .image),
        ]
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            let look = appearance == .aqua ? "light" : "dark"
            for (name, status, media) in statuses {
                let view = card(CGSize(width: 1440, height: 900), media: media, duration: media == .video ? 65 : nil)
                let window = NSWindow(contentRect: CGRect(origin: CGPoint(x: -4000, y: -4000), size: view.frame.size),
                                      styleMask: .borderless, backing: .buffered, defer: false)
                window.appearance = NSAppearance(named: appearance)
                window.contentView = view
                view.setStatus(status)
                view.layoutSubtreeIfNeeded()
                view.displayIfNeeded()
                let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
                view.cacheDisplay(in: view.bounds, to: rep)
                let data = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
                try data.write(to: URL(fileURLWithPath: dir).appendingPathComponent("upload-\(name)-\(look).png"))
            }
        }
    }
}
