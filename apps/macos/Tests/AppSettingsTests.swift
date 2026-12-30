import XCTest
@testable import NotBoringScreenshot

final class AppSettingsTests: XCTestCase {
    private var suiteName: String!
    private var fresh: UserDefaults!

    override func setUp() {
        super.setUp()
        suiteName = "AppSettingsTests.\(UUID().uuidString)"
        fresh = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        fresh.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    func testDefaults() {
        let s = AppSettings(defaults: fresh)
        XCTAssertTrue(s.showOverlayAfterCapture); XCTAssertFalse(s.copyAfterCapture); XCTAssertFalse(s.saveAfterCapture)
        XCTAssertEqual(s.saveFolder.lastPathComponent, "Desktop")
        XCTAssertEqual(s.overlaySide, .left); XCTAssertFalse(s.autoCloseEnabled); XCTAssertNil(s.autoCloseSeconds)
        XCTAssertTrue(s.windowShadow); XCTAssertFalse(s.showCursorInFullscreen); XCTAssertFalse(s.hasCompletedOnboarding)
    }

    func testValuesPersistAcrossInstances() {
        let a = AppSettings(defaults: fresh); a.overlaySide = .right; a.autoCloseEnabled = true; a.autoCloseInterval = .m5
        a.copyAfterCapture = true
        let b = AppSettings(defaults: fresh)
        XCTAssertEqual(b.overlaySide, .right); XCTAssertEqual(b.autoCloseSeconds, 300); XCTAssertTrue(b.copyAfterCapture)
    }

    func testAutoCloseSeconds() {
        let s = AppSettings(defaults: fresh)
        s.autoCloseEnabled = false; XCTAssertNil(s.autoCloseSeconds)
        XCTAssertEqual(AutoCloseInterval.s30.seconds, 30); XCTAssertEqual(AutoCloseInterval.m10.seconds, 600)
        s.autoCloseEnabled = true; s.autoCloseInterval = .s10; XCTAssertEqual(s.autoCloseSeconds, 10)
    }

    func testUnknownStoredValueFallsBackToDefault() {
        fresh.set("sideways", forKey: "overlaySide")
        XCTAssertEqual(AppSettings(defaults: fresh).overlaySide, .left)
    }

    func testSaveFolderPersists() {
        let a = AppSettings(defaults: fresh)
        a.saveFolder = URL(fileURLWithPath: "/tmp/nbs-shots", isDirectory: true)
        XCTAssertEqual(AppSettings(defaults: fresh).saveFolder.path, "/tmp/nbs-shots")
    }

    // MARK: Later settings

    func testNewSettingsHaveTheirDefaults() {
        let s = AppSettings(defaults: fresh)
        XCTAssertFalse(s.playSounds); XCTAssertEqual(s.shutterSound, .standard); XCTAssertTrue(s.showMenuBarIcon)
        XCTAssertFalse(s.annotateAfterCapture); XCTAssertFalse(s.pinAfterCapture); XCTAssertFalse(s.uploadAfterCapture)
        XCTAssertEqual(s.windowBackground, .wallpaper); XCTAssertEqual(s.windowPadding, 0.5)
        XCTAssertTrue(s.moveOverlayToActiveScreen); XCTAssertEqual(s.overlaySize, 2)
        XCTAssertFalse(s.autoCloseEnabled); XCTAssertEqual(s.autoCloseAction, .saveAndClose); XCTAssertEqual(s.autoCloseInterval, .s30)
        XCTAssertTrue(s.closeAfterDragging); XCTAssertTrue(s.closeAfterUploading)
        XCTAssertEqual(s.saveButtonBehavior, .exportLocation); XCTAssertEqual(s.fileFormat, .png)
        XCTAssertFalse(s.scaleRetinaTo1x); XCTAssertFalse(s.convertToSRGB); XCTAssertFalse(s.addBorder)
        XCTAssertEqual(s.crosshairMode, .disabled); XCTAssertTrue(s.retinaSuffix); XCTAssertEqual(s.clipboardMode, .fileAndImage)
        XCTAssertTrue(s.pinRoundedCorners); XCTAssertTrue(s.pinShadow); XCTAssertTrue(s.pinBorder)
        XCTAssertFalse(s.inverseArrowDirection); XCTAssertTrue(s.smoothDrawing); XCTAssertTrue(s.shadowOnObjects)
        XCTAssertFalse(s.showColorNames); XCTAssertFalse(s.editorAlwaysOnTop); XCTAssertTrue(s.editorShowsDockIcon)
    }

    func testEachNewSettingPersists() {
        let a = AppSettings(defaults: fresh)
        a.playSounds = true; a.shutterSound = .submarine; a.showMenuBarIcon = false
        a.annotateAfterCapture = true; a.pinAfterCapture = true; a.uploadAfterCapture = true
        a.windowBackground = .transparent; a.windowPadding = 0.8
        a.moveOverlayToActiveScreen = false; a.overlaySize = 4
        a.autoCloseEnabled = true; a.autoCloseAction = .close; a.autoCloseInterval = .m10
        a.closeAfterDragging = false; a.closeAfterUploading = false
        a.saveButtonBehavior = .askEveryTime; a.fileFormat = .heic
        a.scaleRetinaTo1x = true; a.convertToSRGB = true; a.addBorder = true
        a.crosshairMode = .enabled; a.retinaSuffix = false; a.clipboardMode = .fileOnly
        a.pinRoundedCorners = false; a.pinShadow = false; a.pinBorder = false
        a.inverseArrowDirection = true; a.smoothDrawing = false; a.shadowOnObjects = false
        a.showColorNames = true; a.editorAlwaysOnTop = true; a.editorShowsDockIcon = false

        let b = AppSettings(defaults: fresh)
        XCTAssertTrue(b.playSounds); XCTAssertEqual(b.shutterSound, .submarine); XCTAssertFalse(b.showMenuBarIcon)
        XCTAssertTrue(b.annotateAfterCapture); XCTAssertTrue(b.pinAfterCapture); XCTAssertTrue(b.uploadAfterCapture)
        XCTAssertEqual(b.windowBackground, .transparent); XCTAssertEqual(b.windowPadding, 0.8)
        XCTAssertFalse(b.moveOverlayToActiveScreen); XCTAssertEqual(b.overlaySize, 4)
        XCTAssertTrue(b.autoCloseEnabled); XCTAssertEqual(b.autoCloseAction, .close); XCTAssertEqual(b.autoCloseInterval, .m10)
        XCTAssertFalse(b.closeAfterDragging); XCTAssertFalse(b.closeAfterUploading)
        XCTAssertEqual(b.saveButtonBehavior, .askEveryTime); XCTAssertEqual(b.fileFormat, .heic)
        XCTAssertTrue(b.scaleRetinaTo1x); XCTAssertTrue(b.convertToSRGB); XCTAssertTrue(b.addBorder)
        XCTAssertEqual(b.crosshairMode, .enabled); XCTAssertFalse(b.retinaSuffix); XCTAssertEqual(b.clipboardMode, .fileOnly)
        XCTAssertFalse(b.pinRoundedCorners); XCTAssertFalse(b.pinShadow); XCTAssertFalse(b.pinBorder)
        XCTAssertTrue(b.inverseArrowDirection); XCTAssertFalse(b.smoothDrawing); XCTAssertFalse(b.shadowOnObjects)
        XCTAssertTrue(b.showColorNames); XCTAssertTrue(b.editorAlwaysOnTop); XCTAssertFalse(b.editorShowsDockIcon)
    }

    func testAutoCloseMigratesFromTheOldPopup() {
        fresh.set("m5", forKey: "overlayAutoClose")
        let a = AppSettings(defaults: fresh)
        XCTAssertTrue(a.autoCloseEnabled); XCTAssertEqual(a.autoCloseInterval, .m5); XCTAssertEqual(a.autoCloseAction, .close)
        XCTAssertNil(fresh.object(forKey: "overlayAutoClose"), "the old key is removed")
        a.autoCloseInterval = .s10                          // a later change is not undone by a second launch
        let b = AppSettings(defaults: fresh)
        XCTAssertTrue(b.autoCloseEnabled); XCTAssertEqual(b.autoCloseInterval, .s10); XCTAssertEqual(b.autoCloseAction, .close)

        let offSuite = "\(suiteName!).off"
        let off = UserDefaults(suiteName: offSuite)!
        defer { off.removePersistentDomain(forName: offSuite) }
        off.set("off", forKey: "overlayAutoClose")
        let c = AppSettings(defaults: off)
        XCTAssertFalse(c.autoCloseEnabled); XCTAssertEqual(c.autoCloseInterval, .s30)
        XCTAssertNil(off.object(forKey: "overlayAutoClose"))
        XCTAssertFalse(AppSettings(defaults: off).autoCloseEnabled)
    }

    func testMigrationKeepsCloseBehaviourForExistingUsers() {
        fresh.set("s30", forKey: "overlayAutoClose")
        XCTAssertEqual(AppSettings(defaults: fresh).autoCloseAction, .close, "what they had")
        XCTAssertEqual(AppSettings(defaults: fresh).autoCloseAction, .close, "and it stays after the key is gone")
        let newSuite = "\(suiteName!).new"
        let new = UserDefaults(suiteName: newSuite)!
        defer { new.removePersistentDomain(forName: newSuite) }
        XCTAssertEqual(AppSettings(defaults: new).autoCloseAction, .saveAndClose)
    }

    func testPaddingPoints() {
        let s = AppSettings(defaults: fresh)
        for (value, points) in [(0.0, 24.0), (0.25, 44.0), (0.5, 64.0), (0.75, 96.0), (1.0, 128.0)] {
            s.windowPadding = value
            XCTAssertEqual(s.windowPaddingPoints, CGFloat(points), accuracy: 0.0001, "padding \(value)")
        }
    }

    func testThePaddingSlidersThirdStopIsTheDefault() {
        let s = AppSettings(defaults: fresh)
        XCTAssertEqual(s.windowPaddingStop, 2)
        for (stop, points) in [(0.0, 24.0), (1, 44), (2, 64), (4, 96), (6, 128)] {
            s.windowPaddingStop = stop
            XCTAssertEqual(s.windowPaddingPoints, CGFloat(points), accuracy: 0.0001)
            XCTAssertEqual(s.windowPaddingStop, stop, accuracy: 0.0001)
        }
    }

    func testOutOfRangeValuesAreClamped() {
        fresh.set(9, forKey: "overlaySize")
        fresh.set(-1.0, forKey: "windowPadding")
        fresh.set("loud", forKey: "shutterSound")
        let s = AppSettings(defaults: fresh)
        XCTAssertEqual(s.overlaySize, 4)
        XCTAssertEqual(s.windowPadding, 0)
        XCTAssertEqual(s.shutterSound, .standard, "an unknown case falls back to the default")
        XCTAssertEqual(s.overlayScale, 1.4)
        XCTAssertEqual(AppSettings.overlayScales, [0.7, 0.85, 1.0, 1.2, 1.4])
    }
}
