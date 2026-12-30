import AppKit
import XCTest
@testable import NotBoringScreenshot

/// A pinned image's hover controls, its lock, and tooltips.
@MainActor
final class PinControlsTests: XCTestCase {
    private var tmp: URL!
    private var suiteName: String!
    private var settings: AppSettings!
    private var env: AppEnvironment!
    private static let farAway = CGPoint(x: -99_999, y: -99_999)

    override func setUp() async throws {
        tmp = try makeTempFolder("PinControlsTests")
        suiteName = "PinControlsTests.\(UUID().uuidString)"
        settings = AppSettings(defaults: UserDefaults(suiteName: suiteName)!)
        let permission = FakePermission()
        permission.isGranted = true
        env = AppEnvironment(settings: settings, permission: permission)
        // Never the real pointer, the real keyboard or the real cache.
        env.pins.pointerLocation = { Self.farAway }
        env.pins.cardHoldsKeyboard = { false }
        env.pins.giveKeyboard = { _ in }
        env.pins.dragCopies = DragCopyJanitor(store: CaptureStore(root: tmp.appendingPathComponent("Captures")), schedule: { _, _ in })
    }

    override func tearDown() async throws {
        env.closeAllOverlays()
        env.closeAllPinned()
        env = nil
        UserDefaults().removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: tmp)
    }

    private func capture(width: Int = 400, height: Int = 300) throws -> Capture {
        let file = tmp.appendingPathComponent("\(UUID().uuidString).png")
        try ImageFileWriter.writePNG(makeTestImage(width: width, height: height), scale: 1, to: file)
        return Capture(id: UUID(), fileURL: file, pixelSize: CGSize(width: width, height: height), scale: 1, kind: .area,
                       screenRect: nil, displayID: CGMainDisplayID(), createdAt: Date(), savedURL: nil)
    }

    private func pin(width: Int = 400, height: Int = 300) throws -> PinPanel {
        env.pin(try capture(width: width, height: height))
        return try XCTUnwrap(env.pins.panels.last)
    }

    private func key(_ code: UInt16, _ characters: String = "", flags: NSEvent.ModifierFlags = []) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
                                       context: nil, characters: characters, charactersIgnoringModifiers: characters,
                                       isARepeat: false, keyCode: code))
    }

    // MARK: Hover

    func testControlsShowOnlyWhileThePointerIsOnThePin() throws {
        let panel = try pin()
        XCTAssertFalse(panel.controls.isShown)
        panel.pointerChanged(inside: true, animated: false)
        XCTAssertTrue(panel.controls.isShown)
        XCTAssertEqual(panel.controls.alphaValue, 1)
        panel.pointerChanged(inside: false, animated: false)
        XCTAssertFalse(panel.controls.isShown)
        XCTAssertEqual(panel.controls.alphaValue, 0)
    }

    func testAPinMadeUnderThePointerShowsItsControlsAtOnce() throws {
        let first = try pin()
        let centre = CGPoint(x: first.frame.midX, y: first.frame.midY)
        env.pins.pinClose(first)
        env.pins.pointerLocation = { centre }
        XCTAssertTrue(try pin().controls.isShown)
    }

    func testHiddenControlsTakeNoClicks() throws {
        let panel = try pin()
        let onClose = try XCTUnwrap(panel.controls.layoutInUse.close)
        let point = CGPoint(x: onClose.midX, y: onClose.midY)
        XCTAssertNil(panel.controls.hitTest(point), "an invisible button must not close the pin")
        panel.pointerChanged(inside: true, animated: false)
        XCTAssertTrue(panel.controls.hitTest(point) === panel.controls.closeButton)
        XCTAssertNil(panel.controls.hitTest(CGPoint(x: 200, y: 150)), "the rest of the pin stays draggable")
    }

    func testControlsFollowThePinsSize() throws {
        let panel = try pin(width: 400, height: 300)
        XCTAssertEqual(panel.controls.layoutInUse, PinLayout.controls(in: CGSize(width: 400, height: 300)))
        XCTAssertFalse(panel.controls.sizeReadout.isHidden)
        XCTAssertFalse(panel.controls.dragHandle.isHidden)
        XCTAssertEqual(panel.controls.closeButton.frame, CGRect(x: 10, y: 268, width: 22, height: 22))

        let small = try pin(width: 60, height: 40)
        XCTAssertFalse(small.controls.closeButton.isHidden)
        XCTAssertTrue(small.controls.lockButton.isHidden)
        XCTAssertTrue(try pin(width: 30, height: 30).controls.closeButton.isHidden)
    }

    // MARK: Buttons

    func testCloseButtonClosesThePinAndLeavesItsCard() throws {
        let c = try capture()
        env.present(c)
        env.pin(c)
        let panel = try XCTUnwrap(env.pins.panels.first)
        panel.pointerChanged(inside: true, animated: false)
        panel.controls.closeButton.performClick(nil)
        XCTAssertTrue(env.pins.panels.isEmpty)
        XCTAssertTrue(env.quickAccess.isShowing(id: c.id))
    }

    func testSizeReadoutFollowsTheZoomAndAClickRestoresActualSize() throws {
        let panel = try pin()
        XCTAssertEqual(panel.controls.sizeReadout.attributedTitle.string, "100%")
        XCTAssertTrue(panel.performKeyEquivalent(with: try key(24, "=", flags: .command)))
        XCTAssertEqual(panel.controls.sizeReadout.attributedTitle.string, "110%")
        XCTAssertEqual(panel.frame.size.width, 440, accuracy: 0.01)
        panel.pointerChanged(inside: true, animated: false)
        panel.controls.sizeReadout.performClick(nil)
        XCTAssertEqual(panel.controls.sizeReadout.attributedTitle.string, "100%")
        XCTAssertEqual(panel.frame.size, CGSize(width: 400, height: 300))
    }

    func testSizeReadoutText() {
        XCTAssertEqual(PinSizeReadout.text(zoom: 0.1), "10%")
        XCTAssertEqual(PinSizeReadout.text(zoom: 1.3), "130%")
        XCTAssertEqual(PinSizeReadout.text(zoom: 4), "400%")
    }

    func testTheSizeKnowsWhatIsBehindIt() throws {
        func picture(top: CGFloat, below: CGFloat) throws -> CGImage {
            let context = try XCTUnwrap(CGContext(data: nil, width: 600, height: 400, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.setFillColor(CGColor(gray: below, alpha: 1)); context.fill(CGRect(x: 0, y: 0, width: 600, height: 400))
            context.setFillColor(CGColor(gray: top, alpha: 1)); context.fill(CGRect(x: 0, y: 300, width: 600, height: 100))
            return try XCTUnwrap(context.makeImage())
        }
        let size = CGSize(width: 300, height: 200)
        XCTAssertTrue(PinSizeReadout.isDark(try picture(top: 0.2, below: 1), size: size))
        XCTAssertFalse(PinSizeReadout.isDark(try picture(top: 0.9, below: 0), size: size))
        XCTAssertFalse(PinSizeReadout.isDark(try picture(top: 0.2, below: 1), size: .zero))
    }

    // MARK: Lock

    func testLockButtonLocksThePin() throws {
        let panel = try pin()
        panel.pointerChanged(inside: true, animated: false)
        XCTAssertTrue(panel.isMovable)
        XCTAssertTrue(panel.canBecomeKey)
        panel.controls.lockButton.performClick(nil)
        XCTAssertTrue(panel.isLocked)
        XCTAssertTrue(panel.ignoresMouseEvents, "clicks go to what is beneath")
        XCTAssertFalse(panel.isMovable)
        XCTAssertFalse(panel.canBecomeKey, "no key reaches a locked pin")
        XCTAssertFalse(panel.controls.isShown, "put away at once: no mouse-exit will come")
        panel.pointerChanged(inside: true, animated: false)
        XCTAssertFalse(panel.controls.isShown, "a locked pin shows no controls")
    }

    func testALockedPinCannotBeMovedResizedOrClosedByKeys() throws {
        let panel = try pin()
        _ = panel.performKeyEquivalent(with: try key(24, "=", flags: .command))
        let frame = panel.frame
        panel.setLocked(true)
        panel.keyDown(with: try key(124))                                   // right arrow
        panel.keyDown(with: try key(126, flags: .shift))                    // shift-up
        _ = panel.performKeyEquivalent(with: try key(24, "=", flags: .command))
        _ = panel.performKeyEquivalent(with: try key(27, "-", flags: .command))
        panel.actualSize()
        XCTAssertEqual(panel.frame, frame)
        XCTAssertEqual(panel.model.frame, frame)
        panel.keyDown(with: try key(53))                                    // Esc
        panel.cancelOperation(nil)
        _ = panel.performKeyEquivalent(with: try key(13, "w", flags: .command))
        XCTAssertEqual(env.pins.panels.count, 1, "still pinned")
    }

    func testAnUnlockedPinMovesWithTheArrowKeysAgain() throws {
        let panel = try pin()
        let origin = panel.frame.origin
        panel.setLocked(true)
        env.pins.unlockAll()
        XCTAssertFalse(panel.isLocked)
        XCTAssertFalse(panel.ignoresMouseEvents)
        XCTAssertTrue(panel.isMovable)
        panel.keyDown(with: try key(124))
        XCTAssertEqual(panel.frame.origin.x, origin.x + 1)
        panel.keyDown(with: try key(126, flags: .shift))
        XCTAssertEqual(panel.frame.origin.y, origin.y + 10)
    }

    func testLockingAPinNeverMakesItDisappear() throws {
        let panel = try pin()
        let onLock = try XCTUnwrap(panel.controls.layoutInUse.lock)
        let onPin = CGPoint(x: panel.frame.minX + onLock.midX, y: panel.frame.minY + onLock.midY)
        env.pins.pointerLocation = { onPin }
        panel.pointerChanged(inside: true, animated: false)
        panel.controls.lockButton.performClick(nil)
        XCTAssertTrue(panel.isLocked)
        // Under the click, away, and back again.
        for pointer in [onPin, Self.farAway, onPin] {
            env.pins.pointerLocation = { pointer }
            env.pins.checkPointer()
            letFadesEnd()
            XCTAssertEqual(panel.alphaValue, 1, accuracy: 0.001)
        }
    }

    func testTheDefaultLookTakesClicksOnItsControls() throws {
        // The default pin sits in the system frame; the controls are inside it.
        let panel = try pin()
        XCTAssertEqual(panel.style, .standard)
        let content = try XCTUnwrap(panel.contentView)
        content.layoutSubtreeIfNeeded()
        let onClose = try XCTUnwrap(panel.controls.layoutInUse.close)
        let point = CGPoint(x: onClose.midX, y: onClose.midY)
        XCTAssertFalse(content.hitTest(point) === panel.controls.closeButton, "hidden: no click")
        panel.pointerChanged(inside: true, animated: false)
        XCTAssertTrue(content.hitTest(point) === panel.controls.closeButton)
        let onLock = try XCTUnwrap(panel.controls.layoutInUse.lock)
        XCTAssertTrue(content.hitTest(CGPoint(x: onLock.midX, y: onLock.midY)) === panel.controls.lockButton)
    }

    /// Runs until a fade started now is over, so that what is read is what
    /// stays on screen.
    private func letFadesEnd() {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: Motion.duration + 0.1))
    }

    // MARK: Unlocking from the pin

    func testHoveringALockedPinShowsAnUnlockButtonWhereTheLockWas() throws {
        let panel = try pin()
        panel.setLocked(true)
        XCTAssertFalse(panel.isUnlockShown, "nothing to see while the pointer is away")
        let lock = try XCTUnwrap(PinLayout.controls(in: panel.frame.size).lock)
        env.pins.pointerLocation = { CGPoint(x: panel.frame.midX, y: panel.frame.midY) }
        env.pins.checkPointer()
        XCTAssertTrue(panel.isUnlockShown)
        let unlock = try XCTUnwrap(panel.unlockPanel)
        XCTAssertEqual(unlock.frame, lock.offsetBy(dx: panel.frame.minX, dy: panel.frame.minY), "where the lock button was")
        XCTAssertFalse(unlock.ignoresMouseEvents, "the one part of a locked pin that takes a click")
        XCTAssertTrue(panel.ignoresMouseEvents, "the pin itself still lets clicks through")

        env.pins.pointerLocation = { Self.farAway }
        env.pins.checkPointer()
        XCTAssertFalse(panel.isUnlockShown)
        XCTAssertTrue(unlock.ignoresMouseEvents, "unseen, it must not swallow clicks")
    }

    func testClickingTheUnlockButtonUnlocksThePin() throws {
        let panel = try pin()
        panel.setLocked(true)
        let pointer = CGPoint(x: panel.unlockFrame.midX, y: panel.unlockFrame.midY)
        env.pins.pointerLocation = { pointer }
        env.pins.checkPointer()
        try XCTUnwrap(panel.unlockPanel).button.performClick(nil)
        XCTAssertFalse(panel.isLocked)
        XCTAssertFalse(panel.ignoresMouseEvents)
        XCTAssertTrue(panel.isMovable)
        XCTAssertNil(panel.unlockPanel)
        XCTAssertFalse(panel.isUnlockShown)
        XCTAssertTrue(panel.controls.isShown, "the pointer is on the pin, so its controls are back")
        XCTAssertFalse(env.pins.isWatchingPointer)
    }

    func testRightAfterLockingTheUnlockButtonIsUnderThePointer() throws {
        // Lock and unlock are one button in one place: a second click undoes the first.
        let panel = try pin()
        let onLock = try XCTUnwrap(panel.controls.layoutInUse.lock)
        let pointer = CGPoint(x: panel.frame.minX + onLock.midX, y: panel.frame.minY + onLock.midY)
        env.pins.pointerLocation = { pointer }
        panel.pointerChanged(inside: true, animated: false)
        panel.controls.lockButton.performClick(nil)
        XCTAssertTrue(panel.isLocked)
        XCTAssertTrue(panel.isUnlockShown)
        XCTAssertTrue(try XCTUnwrap(panel.unlockPanel).frame.contains(pointer))
        try XCTUnwrap(panel.unlockPanel).button.performClick(nil)
        XCTAssertFalse(panel.isLocked)
    }

    func testTheUnlockButtonIsCaptureChrome() throws {
        let panel = try pin()
        panel.setLocked(true)
        env.pins.pointerLocation = { CGPoint(x: panel.frame.midX, y: panel.frame.midY) }
        env.pins.checkPointer()
        let unlock = try XCTUnwrap(panel.unlockPanel)
        XCTAssertFalse(CaptureVisibility.appearsInCaptures(unlock), "never in a capture")
        XCTAssertFalse(unlock.canBecomeKey, "never takes the keyboard")
        XCTAssertEqual(unlock.button.toolTip, "Unlock")
        XCTAssertTrue(unlock.allowsToolTipsWhenApplicationIsInactive)
        XCTAssertEqual(unlock.frame.size, CGSize(width: PinLayout.buttonDiameter, height: PinLayout.buttonDiameter))
    }

    func testATinyLockedPinStillOffersUnlock() throws {
        let panel = try pin(width: 40, height: 30)
        XCTAssertEqual(panel.controls.layoutInUse, .none)
        panel.setLocked(true)
        env.pins.pointerLocation = { CGPoint(x: panel.frame.midX, y: panel.frame.midY) }
        env.pins.checkPointer()
        let unlock = try XCTUnwrap(panel.unlockPanel)
        XCTAssertEqual(unlock.frame.midX, panel.frame.midX, accuracy: 0.5)
        XCTAssertEqual(unlock.frame.midY, panel.frame.midY, accuracy: 0.5)
        // The pointer may rest anywhere on the button, even past the pin's edge.
        env.pins.pointerLocation = { CGPoint(x: unlock.frame.minX + 1, y: unlock.frame.maxY - 1) }
        env.pins.checkPointer()
        XCTAssertTrue(panel.isUnlockShown)
    }

    func testClosingOrUnlockingAllRemovesTheUnlockButton() throws {
        let panel = try pin()
        panel.setLocked(true)
        env.pins.pointerLocation = { CGPoint(x: panel.frame.midX, y: panel.frame.midY) }
        env.pins.checkPointer()
        XCTAssertNotNil(panel.unlockPanel)
        env.pins.unlockAll()
        XCTAssertNil(panel.unlockPanel)
        panel.setLocked(true)
        env.pins.checkPointer()
        XCTAssertNotNil(panel.unlockPanel)
        env.pins.closeAll()
        XCTAssertNil(panel.unlockPanel)
    }

    // MARK: Corners

    func testAPinAndACardShareOneCornerRadius() throws {
        XCTAssertEqual(CornerRadius.floating, 18)
        XCTAssertEqual(OverlayLayout.cardCornerRadius, CornerRadius.floating)
        XCTAssertEqual(ChromeDrawing.capturePanelCornerRadius, CornerRadius.panel)
        XCTAssertEqual(ChromeDrawing.modeButtonCornerRadius, CornerRadius.panel - ChromeDrawing.capturePanelInset, "a button's corner follows its panel's")
        XCTAssertEqual(try pin().imageCornerRadius, CornerRadius.floating)
        XCTAssertEqual(try pin(width: 1200, height: 800).imageCornerRadius, CornerRadius.floating)
    }

    func testOnlyAPinTooSmallToCarryTheRadiusGetsLess() throws {
        XCTAssertEqual(CornerRadius.floating(for: CGSize(width: 400, height: 300)), 18)
        XCTAssertEqual(CornerRadius.floating(for: CGSize(width: 240, height: 72)), 18)
        XCTAssertEqual(CornerRadius.floating(for: CGSize(width: 60, height: 40)), 10)
        XCTAssertEqual(try pin(width: 60, height: 40).imageCornerRadius, 10)
        // Resized past the limit, a pin takes the radius its new size carries.
        let panel = try pin(width: 100, height: 80)
        XCTAssertEqual(panel.imageCornerRadius, 18)
        for _ in 0..<5 { _ = panel.performKeyEquivalent(with: try key(27, "-", flags: .command)) }
        XCTAssertEqual(panel.frame.size.height, 40, accuracy: 0.01)
        XCTAssertEqual(panel.imageCornerRadius, 10)
        settings.pinRoundedCorners = false
        XCTAssertEqual(PinPanel(capture: panel.capture, origin: .zero, style: PinStyle(settings: settings)).imageCornerRadius, 0)
    }

    func testALockedPinKeepsItsOpacityUnderThePointer() throws {
        let panel = try pin()
        panel.keyDown(with: try key(23, "5"))
        panel.setLocked(true)
        env.pins.pointerLocation = { CGPoint(x: panel.frame.midX, y: panel.frame.midY) }
        env.pins.checkPointer()
        letFadesEnd()
        XCTAssertTrue(panel.isUnlockShown, "only its buttons appear")
        XCTAssertEqual(panel.pictureAlpha, 0.5, accuracy: 0.001)
    }

    func testOnlyTheLockedPinUnderThePointerShowsItsUnlockButton() throws {
        let unlocked = try pin()
        let locked = try pin()
        let elsewhere = try pin()
        // Moved before it is locked: afterwards nothing moves it.
        elsewhere.setFrameOrigin(CGPoint(x: locked.frame.maxX + 500, y: locked.frame.minY))
        locked.setLocked(true)
        elsewhere.setLocked(true)
        env.pins.pointerLocation = { CGPoint(x: locked.frame.midX, y: locked.frame.midY) }
        env.pins.checkPointer()
        XCTAssertTrue(locked.isUnlockShown)
        XCTAssertFalse(unlocked.isUnlockShown)
        XCTAssertFalse(elsewhere.isUnlockShown)
    }

    func testUnlockingFromTheMenuTakesTheUnlockButtonAway() throws {
        let panel = try pin()
        panel.setLocked(true)
        env.pins.pointerLocation = { CGPoint(x: panel.frame.midX, y: panel.frame.midY) }
        env.pins.checkPointer()
        XCTAssertTrue(panel.isUnlockShown)
        env.unlockAllPinned()
        XCTAssertFalse(panel.isUnlockShown)
        XCTAssertNil(panel.unlockPanel)
    }

    func testUnlockingUnderThePointerShowsTheControls() throws {
        let panel = try pin()
        panel.setLocked(true)
        env.pins.pointerLocation = { CGPoint(x: panel.frame.midX, y: panel.frame.midY) }
        env.pins.unlockAll()
        XCTAssertTrue(panel.controls.isShown)
        panel.setLocked(true)
        env.pins.pointerLocation = { Self.farAway }
        env.pins.unlockAll()
        XCTAssertFalse(panel.controls.isShown)
    }

    func testThePointerIsWatchedOnlyWhileALockedPinIsShowing() throws {
        let panel = try pin()
        XCTAssertFalse(env.pins.isWatchingPointer)
        panel.setLocked(true)
        XCTAssertTrue(env.pins.isWatchingPointer)
        env.pins.toggleVisibility()
        XCTAssertFalse(env.pins.isWatchingPointer, "hidden pins need no watching")
        env.pins.toggleVisibility()
        XCTAssertTrue(env.pins.isWatchingPointer)
        env.pins.unlockAll()
        XCTAssertFalse(env.pins.isWatchingPointer)
        panel.setLocked(true)
        env.pins.closeAll()
        XCTAssertFalse(env.pins.isWatchingPointer)
    }

    func testNothingMovesALockedPin() throws {
        let panel = try pin()
        let frame = panel.frame
        panel.setLocked(true)
        panel.setFrameOrigin(CGPoint(x: frame.minX + 300, y: frame.minY + 40))
        panel.windowDidMove(Notification(name: NSWindow.didMoveNotification, object: panel))
        XCTAssertEqual(panel.frame, frame, "put back where it was locked")
    }

    func testALockedPinCanBeClosedToo() throws {
        let panel = try pin()
        panel.setLocked(true)
        env.pins.pointerLocation = { CGPoint(x: panel.frame.midX, y: panel.frame.midY) }
        env.pins.checkPointer()
        let close = try XCTUnwrap(panel.closePanel)
        let place = try XCTUnwrap(PinLayout.controls(in: panel.frame.size).close)
        XCTAssertEqual(close.frame, place.offsetBy(dx: panel.frame.minX, dy: panel.frame.minY), "where the close button was")
        XCTAssertFalse(close.ignoresMouseEvents)
        XCTAssertFalse(CaptureVisibility.appearsInCaptures(close), "never in a capture")
        env.pins.pointerLocation = { Self.farAway }
        env.pins.checkPointer()
        XCTAssertTrue(close.ignoresMouseEvents, "unseen, it must not swallow clicks")
        close.button.performClick(nil)
        XCTAssertTrue(env.pins.panels.isEmpty)
        XCTAssertNil(panel.closePanel)
        XCTAssertFalse(env.pins.isWatchingPointer)
    }

    // MARK: Size, opacity and the menu

    func testTheWheelResizesAndTheDigitsFadeOnlyThePicture() throws {
        let panel = try pin()
        // A wheel turned fast reports several lines: one step all the same.
        for lines in [Int32(1), 7] {
            let wheel = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: lines, wheel2: 0, wheel3: 0))
            panel.scrollWheel(with: try XCTUnwrap(NSEvent(cgEvent: wheel)))
        }
        XCTAssertEqual(panel.controls.sizeReadout.attributedTitle.string, "69%")
        XCTAssertEqual(panel.frame, panel.model.frame)
        XCTAssertTrue(panel.performKeyEquivalent(with: try key(29, "0", flags: .command)))
        XCTAssertEqual(panel.frame.size, CGSize(width: 400, height: 300))
        for (digit, opacity) in [("2", 0.2), ("5", 0.5), ("0", 1.0)] {
            panel.keyDown(with: try key(0, digit))
            XCTAssertEqual(panel.pictureAlpha, opacity, accuracy: 0.001)
            XCTAssertEqual(panel.alphaValue, 1, "its buttons stay solid")
            XCTAssertEqual(panel.usesGlassFrame && opacity < 1, false, "no glass behind a faded picture")
        }
        XCTAssertEqual(panel.frame.size, CGSize(width: 400, height: 300), "0 alone is no size")
    }

    private func press(_ title: String, in panel: PinPanel, at index: Int = 0) throws {
        let items = panel.contextMenu().items.filter { $0.title == title }
        try XCTUnwrap(items[index] as? ActionMenuItem).fire()
    }

    func testTheMenuOffersEverythingAPinCanDo() throws {
        let panel = try pin()
        func titles() -> [String] { panel.contextMenu().items.map { $0.isSeparatorItem ? "-" : $0.title } }
        let rest = ["Extract text", "Save As…", "-", "Lock", "-", "Zoom", "50%", "100%", "200%", "-", "Opacity", "20%", "50%", "100%", "-",
                    "Shadow", "Rounded Corners", "Border"]
        XCTAssertEqual(titles().filter { $0 != "Upload to Cloud" }, ["Close", "-", "Open Annotation Tool…", "Copy to Clipboard"] + rest)
        XCTAssertEqual(titles().contains("Upload to Cloud"), env.isCloudAvailable)
        XCTAssertEqual(panel.contextMenu().items.filter { !$0.isSeparatorItem && !$0.isEnabled }.map(\.title), ["Zoom", "Opacity"], "headings")
        let keys = panel.contextMenu().items.filter { !$0.keyEquivalent.isEmpty && $0.title != "Upload to Cloud" }
        XCTAssertEqual(keys.map(\.keyEquivalent), ["w", "e", "c", "s", "l", "0", "2", "5", "0"])
        XCTAssertEqual(keys.map { $0.keyEquivalentModifierMask == .command }, [true, true, true, true, true, true, false, false, false])

        try press("200%", in: panel)
        XCTAssertEqual(panel.frame.size, CGSize(width: 800, height: 600))
        try press("50%", in: panel)
        XCTAssertEqual(panel.frame.size, CGSize(width: 200, height: 150))
        try press("50%", in: panel, at: 1)
        XCTAssertEqual(panel.pictureAlpha, 0.5, accuracy: 0.001)

        let other = try pin()
        try press("Close All", in: other)
        XCTAssertTrue(env.pins.panels.isEmpty)
    }

    func testTheMenuChangesTheLookOfOnePin() throws {
        let panel = try pin(), other = try pin()
        for (title, part) in [("Shadow", \PinStyle.shadow), ("Rounded Corners", \.roundedCorners), ("Border", \.border)] {
            try press(title, in: panel)
            XCTAssertFalse(panel.style[keyPath: part])
            XCTAssertEqual(panel.contextMenu().items.first { $0.title == title }?.state, .off)
        }
        XCTAssertFalse(panel.hasShadow)
        XCTAssertEqual(panel.imageCornerRadius, 0)
        XCTAssertEqual(other.style, .standard)
        XCTAssertTrue(settings.pinRoundedCorners, "Settings are for every pin, and stay as they are")
    }

    func testExtractTextAsksForThisPinsPicture() throws {
        var asked: [UUID] = []
        env.pins.extractText = { asked.append($0.id) }
        let panel = try pin()
        try press("Extract text", in: panel)
        XCTAssertEqual(asked, [panel.capture.id])
    }

    func testCommandLLocks() throws {
        let panel = try pin()
        XCTAssertTrue(panel.performKeyEquivalent(with: try key(37, "l", flags: .command)))
        XCTAssertTrue(panel.isLocked)
    }

    func testLockFromTheMenuDoesTheSame() throws {
        let panel = try pin()
        let item = try XCTUnwrap(panel.contextMenu().items.first { $0.title == "Lock" })
        _ = item.target?.perform(item.action, with: item)
        XCTAssertTrue(panel.isLocked)
        XCTAssertTrue(env.pins.isWatchingPointer)
    }

    // MARK: One pin per capture, and the keyboard

    func testPinningTheSameCaptureAgainKeepsOnePin() throws {
        let c = try capture()
        env.pin(c)
        env.pin(c)
        XCTAssertEqual(env.pins.panels.count, 1)
        env.pin(try capture())
        XCTAssertEqual(env.pins.panels.count, 2)
    }

    func testOnlyACardHandsTheKeyboardToANewPin() throws {
        XCTAssertFalse(PinController.isCard(nil), "another app has the keyboard")
        let editorLike = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.titled],
                                  backing: .buffered, defer: true)
        XCTAssertFalse(PinController.isCard(editorLike), "the editor keeps the keyboard: its keys must go on working after Pin")
        XCTAssertFalse(PinController.isCard(try pin()), "nor does another pin hand it over")
        let c = try capture()
        env.present(c)
        XCTAssertTrue(PinController.isCard(try XCTUnwrap(env.quickAccess.panels[c.id])))
    }

    func testANewPinTakesTheKeyboardOnlyFromACard() throws {
        var given: [PinPanel] = []
        env.pins.giveKeyboard = { given.append($0) }
        _ = try pin()
        XCTAssertTrue(given.isEmpty, "typing in another app, or in the editor, is never interrupted")

        env.pins.cardHoldsKeyboard = { true }
        let c = try capture()
        env.pin(c)
        let panel = try XCTUnwrap(env.pins.panels.last)
        XCTAssertTrue(given.count == 1 && given[0] === panel, "so Esc closes the pin, not the card that was clicked")
        env.pin(c)
        XCTAssertEqual(given.count, 2, "pinning it again brings its pin forward with the keyboard")
        panel.setLocked(true)
        env.pin(c)
        XCTAssertEqual(given.count, 2, "a locked pin never takes the keyboard")
    }

    // MARK: Drag

    func testDragHandleCarriesAReadablyNamedCopy() throws {
        let panel = try pin()
        let url = try XCTUnwrap(env.pins.pinDragFileURL(panel))
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        XCTAssertNotEqual(url, panel.capture.fileURL, "the session file itself is never handed out")
        XCTAssertFalse(url.lastPathComponent.contains(panel.capture.id.uuidString))
        XCTAssertEqual(try Data(contentsOf: url), try Data(contentsOf: panel.capture.fileURL))
        env.pins.pinDragEnded(panel, operation: [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path), "a drag that drops nowhere leaves no copy")
    }

    func testClosingThePinRemovesItsDragCopy() throws {
        let panel = try pin()
        let url = try XCTUnwrap(env.pins.pinDragFileURL(panel))
        env.pins.pinClose(panel)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testTheHandleIsWiredToThePanel() throws {
        let panel = try pin()
        let url = try XCTUnwrap(panel.controls.dragHandle.fileURL?())
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        XCTAssertNotNil(panel.controls.dragHandle.dragImage?())
        panel.controls.dragHandle.onDragEnded?([])
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        XCTAssertFalse(panel.controls.dragHandle.mouseDownCanMoveWindow, "dragging the handle never moves the pin")
    }

    // MARK: Tooltips

    func testEveryPinControlHasAToolTip() throws {
        let controls = try pin().controls
        XCTAssertEqual(controls.closeButton.toolTip, "Close (Esc)")
        XCTAssertEqual(controls.lockButton.toolTip, "Lock in place and click through it")
        XCTAssertEqual(controls.sizeReadout.toolTip, "Size. Click for actual size")
        XCTAssertEqual(controls.dragHandle.toolTip, "Drag into another app")
    }

    func testEveryCardButtonHasAToolTip() {
        let view = ThumbnailView(captureID: UUID(), image: NSImage(size: CGSize(width: 40, height: 30)),
                                 size: OverlayLayout.cardSize, showsUpload: true)
        XCTAssertGreaterThanOrEqual(view.allButtons.count, 6)
        for button in view.allButtons {
            XCTAssertFalse((button.toolTip ?? "").isEmpty, "\(button.title) \(button.accessibilityLabel() ?? "")")
        }
        XCTAssertEqual(Set(view.allButtons.compactMap(\.toolTip)),
                       ["Copy (⌘C)", "Save (⌘S)", "Close (⌘W)", "Pin to the Screen", "Annotate (⌘E)", "Upload (⌘U)"])
    }

    func testSharedButtonsTakeAToolTip() {
        let text = CardButton(title: "Copy", toolTip: "Copy (⌘C)", target: nil, action: #selector(NSObject.description))
        XCTAssertEqual(text.toolTip, "Copy (⌘C)")
        let glyph = CardButton(image: nil, label: "Close", target: nil, action: #selector(NSObject.description))
        XCTAssertEqual(glyph.toolTip, "Close", "a glyph alone always has one")
        let named = CardButton(image: nil, label: "Close", toolTip: "Close (Esc)", target: nil, action: #selector(NSObject.description))
        XCTAssertEqual(named.toolTip, "Close (Esc)")
        XCTAssertEqual(named.accessibilityLabel(), "Close")
    }

    func testToolTipsShowWhileTheAppIsInTheBackground() throws {
        // A menu bar agent is rarely the active app.
        XCTAssertTrue(try pin().allowsToolTipsWhenApplicationIsInactive)
        let c = try capture()
        env.present(c)
        XCTAssertTrue(try XCTUnwrap(env.quickAccess.panels[c.id]).allowsToolTipsWhenApplicationIsInactive)
    }

    // MARK: Renders

    func testRenderThePinControls() throws {
        guard let dir = ProcessInfo.processInfo.environment["NBS_SNAPSHOT_DIR"] else {
            throw XCTSkip("set NBS_SNAPSHOT_DIR to write the pin renders")
        }
        // Without the glass frame, which cannot be drawn off screen.
        settings.pinBorder = ScreenPhoto.isOn
        for (name, width, height) in [("roomy", 400, 250), ("closeonly", 53, 33), ("narrow", 110, 220), ("short", 320, 60), ("smallest", 72, 42)] {
            let panel = try pin(width: width, height: height)
            let view = try XCTUnwrap(panel.contentView)
            for hovered in [false, true] {
                panel.pointerChanged(inside: hovered, animated: false)
                view.layoutSubtreeIfNeeded()
                view.displayIfNeeded()
                let rep = try ScreenPhoto.picture(of: view)
                let data = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
                try data.write(to: URL(fileURLWithPath: dir).appendingPathComponent("pin-\(name)\(hovered ? "-hover" : "").png"))
            }
        }
        for (name, change) in [("locked", { $0.setLocked(true) }), ("faded", { $0.setOpacity(0.5) })] as [(String, (PinPanel) -> Void)] {
            let panel = try pin(width: 400, height: 250)
            let view = try XCTUnwrap(panel.contentView)
            change(panel)
            panel.pointerChanged(inside: true, animated: false)
            if panel.isLocked { panel.pointerSeen(inside: true) }
            view.layoutSubtreeIfNeeded()
            view.displayIfNeeded()
            // A locked pin's buttons are panels of their own.
            let buttons = [panel.closePanel, panel.unlockPanel].compactMap { $0 }
            guard ScreenPhoto.isOn || buttons.isEmpty else { continue }
            let rep = buttons.isEmpty ? try ScreenPhoto.picture(of: view) : try ScreenPhoto.picture(of: panel, with: buttons)
            let data = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
            try data.write(to: URL(fileURLWithPath: dir).appendingPathComponent("pin-\(name)-hover.png"))
        }
    }
}
