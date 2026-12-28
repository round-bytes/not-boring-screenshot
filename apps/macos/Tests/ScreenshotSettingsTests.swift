import AppKit
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import NotBoringScreenshot

/// A `width`×`height` image filled with one colour, in `space`. `clear`
/// leaves it fully transparent except a 1-pixel opaque red dot at (0, 0).
private func solidImage(width: Int, height: Int, space: CGColorSpace = CGColorSpace(name: CGColorSpace.sRGB)!,
                        rgba: (CGFloat, CGFloat, CGFloat, CGFloat) = (0.1, 0.5, 0.9, 1)) -> CGImage {
    let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                        space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setFillColor(CGColor(colorSpace: space, components: [rgba.0, rgba.1, rgba.2, rgba.3])!)
    ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
    return ctx.makeImage()!
}

/// RGBA bytes of `image`, top row first, drawn into `space` (default: the
/// image's own, so nothing is converted).
private func pixels(of image: CGImage, in space: CGColorSpace? = nil) -> [[UInt8]] {
    let w = image.width, h = image.height
    let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                        space: space ?? image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setBlendMode(.copy)
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
    let p = ctx.data!.assumingMemoryBound(to: UInt8.self)
    return (0..<(w * h)).map { i in [p[i * 4], p[i * 4 + 1], p[i * 4 + 2], p[i * 4 + 3]] }
}

private func decode(_ data: Data) -> CGImage? {
    guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
    return CGImageSourceCreateImageAtIndex(source, 0, nil)
}

private func decode(_ url: URL) -> CGImage? {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
    return CGImageSourceCreateImageAtIndex(source, 0, nil)
}

private func typeIdentifier(of url: URL) -> String? {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
    return CGImageSourceGetType(source) as String?
}

final class ScreenshotSettingsTests: XCTestCase {
    private var tmp: URL!
    private var suiteName: String!
    private var settings: AppSettings!
    private var pasteboard: NSPasteboard!

    override func setUpWithError() throws {
        tmp = try makeTempFolder("ScreenshotSettingsTests")
        suiteName = "ScreenshotSettingsTests.\(UUID().uuidString)"
        settings = AppSettings(defaults: UserDefaults(suiteName: suiteName)!)
        settings.saveFolder = tmp
        pasteboard = makeTestPasteboard()
    }

    override func tearDownWithError() throws {
        pasteboard.releaseGlobally()
        UserDefaults().removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: tmp)
    }

    /// A session file of `image` at `scale`, as the coordinator writes it.
    private func capture(_ image: CGImage = makeTestImage(), scale: CGFloat = 2,
                         createdAt: Date = Date(timeIntervalSince1970: 1_800_000_000)) throws -> Capture {
        let store = CaptureStore(root: tmp.appendingPathComponent("Captures"))
        let id = UUID()
        let url = store.newFileURL(id: id)
        try ImageFileWriter.writePNG(image, scale: scale, to: url)
        return Capture(id: id, fileURL: url, pixelSize: CGSize(width: image.width, height: image.height), scale: scale,
                       kind: .area, screenRect: nil, displayID: 1, createdAt: createdAt, savedURL: nil)
    }

    private func options(scale: Bool = false, sRGB: Bool = false, border: Bool = false) -> PostProcessOptions {
        PostProcessOptions(scaleTo1x: scale, convertToSRGB: sRGB, addBorder: border)
    }

    // MARK: Post-processing

    func testScaleTo1xHalvesPixelsAndReportsScale1() {
        let out = CapturePostProcessor.process(CapturedImage(image: makeTestImage(width: 200, height: 100), scale: 2),
                                               options(scale: true))
        XCTAssertEqual(out.image.width, 100)
        XCTAssertEqual(out.image.height, 50)
        XCTAssertEqual(out.scale, 1)
    }

    func testUnscaledCaptureKeepsScale2() {
        let input = CapturedImage(image: makeTestImage(width: 200, height: 100), scale: 2)
        let untouched = CapturePostProcessor.process(input, .none)
        XCTAssertTrue(untouched.image === input.image, "nothing to do: the same image")
        XCTAssertEqual(untouched.scale, 2)
        let bordered = CapturePostProcessor.process(input, options(border: true))
        XCTAssertEqual(bordered.scale, 2)
        XCTAssertEqual(bordered.image.width, 200)
        let oneX = CapturePostProcessor.process(CapturedImage(image: makeTestImage(), scale: 1), options(scale: true))
        XCTAssertEqual(oneX.scale, 1)
        XCTAssertEqual(oneX.image.width, 20, "a 1x capture is not scaled again")
    }

    func testBorderIsOnePixelInside() {
        let input = solidImage(width: 10, height: 10)
        let out = CapturePostProcessor.process(CapturedImage(image: input, scale: 1), options(border: true)).image
        let before = pixels(of: input), after = pixels(of: out)
        func at(_ px: [[UInt8]], _ x: Int, _ y: Int) -> [UInt8] { px[y * 10 + x] }
        for (x, y) in [(0, 0), (5, 0), (0, 5), (9, 5), (5, 9), (9, 9)] {
            XCTAssertLessThan(at(after, x, y)[2], at(before, x, y)[2], "edge pixel (\(x), \(y)) is darkened")
            XCTAssertEqual(at(after, x, y)[3], 255)
        }
        XCTAssertEqual(at(after, 0, 0), at(after, 5, 0), "corners are not darkened twice")
        XCTAssertEqual(at(after, 1, 1), at(before, 1, 1), "pixel (1, 1) is untouched")
        XCTAssertEqual(at(after, 5, 5), at(before, 5, 5))
        // Black at 20% over the blue channel's 0.9.
        XCTAssertEqual(Double(at(after, 5, 0)[2]), Double(at(before, 5, 0)[2]) * 0.8, accuracy: 2)
    }

    func testConvertToSRGBTagsTheFile() throws {
        let p3 = CGColorSpace(name: CGColorSpace.displayP3)!
        let input = solidImage(width: 8, height: 8, space: p3, rgba: (0.2, 0.6, 0.3, 1))
        let kept = CapturePostProcessor.process(CapturedImage(image: input, scale: 2), options(border: true))
        XCTAssertEqual(kept.image.colorSpace?.name, CGColorSpace.displayP3, "off keeps the display's profile")

        let out = CapturePostProcessor.process(CapturedImage(image: input, scale: 2), options(sRGB: true))
        XCTAssertEqual(out.image.colorSpace?.name, CGColorSpace.sRGB)
        XCTAssertNotEqual(pixels(of: out.image)[0], pixels(of: input)[0], "the values are converted, not relabelled")
        let url = tmp.appendingPathComponent("srgb.png")
        try ImageFileWriter.writePNG(out.image, scale: out.scale, to: url)
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let profile = try XCTUnwrap(properties?[kCGImagePropertyProfileName] as? String)
        XCTAssertTrue(profile.contains("sRGB"), profile)
    }

    // MARK: Formats

    func testJPEGFlattensTransparencyOntoWhite() throws {
        let clear = solidImage(width: 8, height: 8, rgba: (0, 0, 0, 0))
        let data = try ExportFormat.encode(clear, scale: 2, as: .jpeg)
        let decoded = try XCTUnwrap(decode(data))
        for px in pixels(of: decoded, in: CGColorSpace(name: CGColorSpace.sRGB)!) {
            XCTAssertGreaterThanOrEqual(px[0], 250); XCTAssertGreaterThanOrEqual(px[1], 250); XCTAssertGreaterThanOrEqual(px[2], 250)
        }
    }

    func testHEICKeepsTransparency() throws {
        let types = CGImageDestinationCopyTypeIdentifiers() as? [String] ?? []
        try XCTSkipUnless(types.contains(UTType.heic.identifier), "this Mac cannot encode HEIC")
        let ctx = CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        ctx.fill(CGRect(x: 16, y: 16, width: 32, height: 32))
        let data = try ExportFormat.encode(ctx.makeImage()!, scale: 1, as: .heic)
        let decoded = try XCTUnwrap(decode(data))
        let px = pixels(of: decoded, in: CGColorSpace(name: CGColorSpace.sRGB)!)
        // HEIC's alpha is lossy too: allow a few levels of noise.
        XCTAssertLessThanOrEqual(px[0][3], 8, "a transparent corner stays transparent")
        XCTAssertGreaterThan(px[32 * 64 + 32][3], 247, "the centre stays opaque")
    }

    func testFormatTypesExtensionsAndMIMETypes() {
        XCTAssertEqual(ExportFormat.allCases.map(\.fileExtension), ["png", "jpg", "heic", "webp"])
        XCTAssertEqual(ExportFormat.allCases.map(\.mimeType), ["image/png", "image/jpeg", "image/heic", "image/webp"])
        XCTAssertEqual(ExportFormat.allCases.map(\.utType), [.png, .jpeg, .heic, .webP])
        XCTAssertEqual(ExportFormat(fileExtension: "JPEG"), .jpeg)
        XCTAssertEqual(ExportFormat(fileExtension: "jpg"), .jpeg)
        XCTAssertNil(ExportFormat(fileExtension: "tiff"))
    }

    func testEncodedFilesCarryTheScaleAsDPI() throws {
        for format in ExportFormat.allCases {
            let data = try ExportFormat.encode(makeTestImage(), scale: 2, as: format)
            let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
            XCTAssertEqual((properties?[kCGImagePropertyDPIWidth] as? NSNumber)?.doubleValue, 144, format.title)
        }
    }

    func testFileNameSuffix() {
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let utc = TimeZone(identifier: "UTC")!
        let base = FileNaming.baseName(for: date, timeZone: utc)
        XCTAssertEqual(FileNaming.fileName(for: date, timeZone: utc, scale: 2, retinaSuffix: true, format: .png), "\(base)@2x.png")
        XCTAssertEqual(FileNaming.fileName(for: date, timeZone: utc, scale: 1, retinaSuffix: true, format: .png), "\(base).png")
        XCTAssertEqual(FileNaming.fileName(for: date, timeZone: utc, scale: 2, retinaSuffix: false, format: .png), "\(base).png")
        XCTAssertEqual(FileNaming.fileName(for: date, timeZone: utc, scale: 2, retinaSuffix: true, format: .jpeg), "\(base)@2x.jpg")
        XCTAssertEqual(FileNaming.fileName(for: date, timeZone: utc, scale: 1, retinaSuffix: false, format: .heic), "\(base).heic")
        XCTAssertEqual(FileNaming.fileName(for: date, timeZone: utc), "\(base).png", "the old call is unchanged")
    }

    // MARK: Saving and copying

    func testSaveUsesTheChosenFormat() throws {
        settings.fileFormat = .jpeg
        let actions = CaptureActions(settings: settings, pasteboard: pasteboard, savePanel: FakeSavePanel())
        let c = try capture()
        let url = try XCTUnwrap(try actions.save(c))
        XCTAssertTrue(url.lastPathComponent.hasSuffix("@2x.jpg"), url.lastPathComponent)
        XCTAssertEqual(typeIdentifier(of: url), UTType.jpeg.identifier)
        XCTAssertEqual(decode(url)?.width, 20)
    }

    func testSaveAsWritesTheFormatTheNameAsks() throws {
        settings.fileFormat = .jpeg
        let panel = FakeSavePanel()
        let actions = CaptureActions(settings: settings, pasteboard: pasteboard, savePanel: panel)
        let c = try capture()
        panel.url = tmp.appendingPathComponent("chosen.png")
        _ = try actions.saveAs(c)
        XCTAssertEqual(typeIdentifier(of: panel.url!), UTType.png.identifier, "an explicit .png name gets PNG")
        XCTAssertTrue(panel.suggestedNames[0].hasSuffix(".jpg"), "the suggested name has the export format")
    }

    func testReplacingAnEarlierSaveKeepsItsNameAndFormat() throws {
        let actions = CaptureActions(settings: settings, pasteboard: pasteboard, savePanel: FakeSavePanel())
        let c = try capture()
        let first = try XCTUnwrap(try actions.save(c))                  // PNG
        settings.fileFormat = .jpeg
        let edited = c.saved(at: first).rewritten(pixelSize: c.pixelSize)
        let second = try XCTUnwrap(try actions.save(edited))
        XCTAssertEqual(second, first, "Save after an edit replaces the earlier file")
        XCTAssertEqual(typeIdentifier(of: second), UTType.png.identifier, "and keeps it a PNG, as its name says")
    }

    @MainActor
    func testClipboardModes() throws {
        let actions = CaptureActions(settings: settings, pasteboard: pasteboard, savePanel: FakeSavePanel())
        let c = try capture()
        settings.clipboardMode = .imageOnly
        actions.copy(c)
        XCTAssertNotNil(pasteboard.data(forType: .png))
        XCTAssertNil(pasteboard.string(forType: .fileURL), "Image only: no file")
        settings.clipboardMode = .fileOnly
        actions.copy(c)
        XCTAssertNil(pasteboard.data(forType: .png), "File only: no image data")
        XCTAssertEqual(pasteboard.string(forType: .fileURL), c.fileURL.absoluteString)
        settings.clipboardMode = .fileAndImage
        actions.copy(c)
        XCTAssertNotNil(pasteboard.data(forType: .png))
        XCTAssertNotNil(pasteboard.string(forType: .fileURL))
    }

    @MainActor
    func testNonPNGPasteboardFileMatchesThePixels() throws {
        let store = CaptureStore(root: tmp.appendingPathComponent("Captures"))
        let janitor = DragCopyJanitor(store: store, schedule: { _, _ in })
        let actions = CaptureActions(settings: settings, pasteboard: pasteboard, savePanel: FakeSavePanel(), exportCopies: janitor)
        settings.fileFormat = .jpeg
        let c = try capture()
        actions.copy(c)
        let url = try XCTUnwrap(pasteboard.string(forType: .fileURL).flatMap(URL.init(string:)))
        XCTAssertNotEqual(url, c.fileURL, "never the PNG session file under a JPEG setting")
        XCTAssertEqual(url.pathExtension, "jpg")
        XCTAssertEqual(typeIdentifier(of: url), UTType.jpeg.identifier)
        let session = pixels(of: try XCTUnwrap(decode(c.fileURL)), in: CGColorSpace(name: CGColorSpace.sRGB)!)
        let offered = pixels(of: try XCTUnwrap(decode(url)), in: CGColorSpace(name: CGColorSpace.sRGB)!)
        XCTAssertEqual(offered.count, session.count)
        for (a, b) in zip(offered, session) {
            for ch in 0..<3 { XCTAssertLessThanOrEqual(abs(Int(a[ch]) - Int(b[ch])), 6) }
        }
        XCTAssertNotNil(pasteboard.data(forType: .png), "the image data stays lossless PNG")

        // One converted file at a time, and it goes with the capture.
        let other = try capture(createdAt: Date(timeIntervalSince1970: 1_800_000_060))
        actions.copy(other)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path), "the next copy replaces the last")
        let url2 = try XCTUnwrap(pasteboard.string(forType: .fileURL).flatMap(URL.init(string:)))
        janitor.captureDeleted(c.id)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url2.path), "another capture's delete leaves it")
        janitor.captureDeleted(other.id)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url2.path))
    }

    @MainActor
    func testDragCopiesUseTheFormat() throws {
        let store = CaptureStore(root: tmp.appendingPathComponent("Captures"))
        let janitor = DragCopyJanitor(store: store, schedule: { _, _ in })
        let actions = CaptureActions(settings: settings, pasteboard: pasteboard, savePanel: FakeSavePanel(), exportCopies: janitor)
        settings.fileFormat = .heic
        let c = try capture()
        let name = actions.exportName(for: c)
        XCTAssertTrue(name.hasSuffix("@2x.heic"), name)
        let url = try XCTUnwrap(janitor.copy(c, name: name, format: settings.fileFormat))
        XCTAssertEqual(typeIdentifier(of: url), UTType.heic.identifier)
        // A saved capture keeps its saved name, with the export format's extension.
        let saved = c.saved(at: tmp.appendingPathComponent("Holiday.png"))
        XCTAssertEqual(actions.exportName(for: saved), "Holiday.heic")
    }

    // MARK: Crosshair

    @MainActor
    func testCrosshairLinesOnlyBeforeTheDrag() async {
        let c = SelectionOverlayController(screens: { [] }, cancelKey: FakeCancelKey(), settings: settings)
        XCTAssertFalse(c.showsGuideLines, "Disabled by default")
        let selecting = Task { await c.select(mode: .area) }
        await Task.yield()
        let p = CGPoint(x: 300, y: 400)
        c.mouseMoved(to: p)
        XCTAssertNil(c.guideLinePoint, "no lines while crosshair mode is off")

        settings.crosshairMode = .enabled
        XCTAssertTrue(c.showsGuideLines, "the setting applies at once")
        XCTAssertEqual(c.guideLinePoint, p, "lines through the pointer while waiting for the drag")
        c.mouseDown(at: p, screenFrame: CGRect(x: 0, y: 0, width: 1440, height: 900), displayID: 1)
        c.mouseDragged(to: CGPoint(x: 350, y: 450))
        XCTAssertNil(c.guideLinePoint, "gone once the drag begins")
        c.cancel()
        _ = await selecting.value
        XCTAssertNil(c.guideLinePoint, "and nothing after the selection ends")

        settings.crosshairMode = .disabled
        XCTAssertFalse(c.showsGuideLines)
    }

    // MARK: Pins

    @MainActor
    func testPinStyleFollowsSettings() async throws {
        let actions = CaptureActions(settings: settings, pasteboard: pasteboard, savePanel: FakeSavePanel())
        let hooks = FakeHooks(isCloudAvailable: false)
        let pins = PinController(actions: actions, hooks: hooks, settings: settings)
        pins.pin(try capture())
        let panel = try XCTUnwrap(pins.panels.first)
        XCTAssertEqual(panel.style, .standard)
        XCTAssertTrue(panel.hasShadow)
        XCTAssertEqual(panel.imageCornerRadius, CornerRadius.floating(for: panel.frame.size))

        settings.pinRoundedCorners = false
        settings.pinShadow = false
        settings.pinBorder = false
        try await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertFalse(panel.hasShadow, "open pins change at once")
        XCTAssertEqual(panel.imageCornerRadius, 0)
        XCTAssertFalse(panel.drawsHairline)
        XCTAssertFalse(panel.usesGlassFrame, "no glass edge either")

        settings.pinBorder = true
        try await Task.sleep(nanoseconds: 50_000_000)
        if #available(macOS 26.0, *) {
            XCTAssertTrue(panel.usesGlassFrame)
            XCTAssertFalse(panel.drawsHairline, "the glass edge replaces the hairline")
        } else {
            XCTAssertTrue(panel.drawsHairline)
        }
        // A new pin starts with the current look.
        pins.pin(try capture())
        XCTAssertEqual(pins.panels.last?.style, PinStyle(roundedCorners: false, shadow: false, border: true))
        pins.closeAll()
    }
}
