import XCTest
@testable import NotBoringScreenshot

final class FakePermission: ScreenCapturePermission {
    var isGranted = false
    private(set) var requestCount = 0
    private(set) var openSettingsCount = 0
    func request() { requestCount += 1 }
    func openSystemSettings() { openSettingsCount += 1 }
}

@MainActor
final class OnboardingModelTests: XCTestCase {
    private var suiteName: String!
    private var settings: AppSettings!
    private var fake: FakePermission!
    private var model: OnboardingModel!
    private var shortcutStore: FakeShortcutStore!
    private var system: FakeSystemShortcuts!

    override func setUp() async throws {
        try await super.setUp()
        suiteName = "OnboardingModelTests.\(UUID().uuidString)"
        settings = AppSettings(defaults: UserDefaults(suiteName: suiteName)!)
        fake = FakePermission()
        shortcutStore = FakeShortcutStore()
        system = FakeSystemShortcuts()
        model = OnboardingModel(permission: fake, settings: settings, shortcuts: shortcutStore, systemShortcuts: system)
    }

    override func tearDown() async throws {
        UserDefaults().removePersistentDomain(forName: suiteName)
        try await super.tearDown()
    }

    func testFirstGrantTapRequestsThenLaterTapsOpenSettings() {
        model.grantTapped(); model.grantTapped()
        XCTAssertEqual(fake.requestCount, 1); XCTAssertEqual(fake.openSettingsCount, 1)
    }

    func testRefreshPublishesGrant() {
        XCTAssertFalse(model.isGranted); fake.isGranted = true; model.refresh(); XCTAssertTrue(model.isGranted)
    }

    func testFinishMarksOnboardingComplete() {
        model.finish(); XCTAssertTrue(settings.hasCompletedOnboarding)
    }

    // MARK: The guide as a sequence

    /// A model as a new process would build it, on the same defaults.
    private func relaunchedModel() -> OnboardingModel {
        OnboardingModel(permission: fake, settings: AppSettings(defaults: UserDefaults(suiteName: suiteName)!),
                        shortcuts: shortcutStore, systemShortcuts: system)
    }

    func testFreshInstallStartsAtWelcome() {
        XCTAssertTrue(OnboardingModel.shouldShowAtLaunch(settings: settings))
        model.start(at: nil)
        XCTAssertEqual(model.step, .welcome)
        XCTAssertEqual(settings.onboardingStep, .welcome)
    }

    func testAFirstRunWalksEveryScreenInOrder() {
        model.start(at: nil)                             // no permission yet
        XCTAssertEqual(model.steps, [.welcome, .permission, .defaultTool, .desktopIcons, .cloud, .tweak, .ready])
        model.advance()
        XCTAssertEqual(model.step, .permission)
        XCTAssertEqual(model.settings.onboardingStep, .permission, "every change is stored")
    }

    func testAGrantedPermissionIsNotAskedFor() {
        fake.isGranted = true
        model = relaunchedModel()                        // granted before launch
        model.start(at: nil)
        var seen: [OnboardingStep] = [model.step]
        model.advance()
        seen.append(model.step)
        model.choose(.alongside)
        while model.step != .ready {
            model.advance()
            seen.append(model.step)
        }
        XCTAssertEqual(seen, [.welcome, .defaultTool, .desktopIcons, .cloud, .tweak, .ready])
    }

    func testSomeoneWithTheKeysAlreadyIsAskedOnlyAboutLogin() {
        fake.isGranted = true
        for key in SystemScreenshotKey.allCases { shortcutStore.setShortcut(key.shortcut, for: key.action) }
        model = relaunchedModel()
        model.start(at: nil)
        model.advance()
        XCTAssertEqual(model.step, .launchAtLogin)
        XCTAssertFalse(model.steps.contains(.defaultTool))
    }

    func testABuildThatCannotUploadAsksNothingAboutIt() {
        fake.isGranted = true
        model = OnboardingModel(permission: fake, settings: settings, shortcuts: shortcutStore, systemShortcuts: system,
                                offersCloud: false)
        model.start(at: .desktopIcons)
        model.advance()
        XCTAssertEqual(model.step, .tweak)
    }

    func testThePermissionScreenOpensWhenAskedForEvenIfGranted() {
        fake.isGranted = true
        model = relaunchedModel()
        model.permissionNeeded()
        XCTAssertEqual(model.step, .permission)
        model.advance()
        XCTAssertEqual(model.step, .defaultTool)
    }

    func testContinueIsBlockedUntilPermissionIsGranted() {
        model.start(at: .permission)
        XCTAssertFalse(model.canContinue)
        model.advance()
        XCTAssertEqual(model.step, .permission)
        fake.isGranted = true
        model.refresh()
        XCTAssertTrue(model.needsRelaunch, "granted in this process: macOS applies it after a relaunch")
        XCTAssertFalse(model.canContinue, "the way on is Relaunch to Continue")
    }

    func testRelaunchResumesAfterThePermission() {
        model.start(at: .permission)
        fake.isGranted = true
        model.refresh()
        model.willRelaunch()
        let next = relaunchedModel()
        XCTAssertTrue(OnboardingModel.shouldShowAtLaunch(settings: next.settings))
        next.start(at: nil)
        XCTAssertEqual(next.step, .defaultTool)
        XCTAssertFalse(next.needsRelaunch)
    }

    func testRestartWithoutTheRelaunchButtonAlsoResumesAfterIt() {
        model.start(at: .permission)
        fake.isGranted = true                           // granted, then macOS (or the user) restarts the app
        let next = relaunchedModel()
        next.start(at: nil)
        XCTAssertEqual(next.step, .defaultTool)
        next.permissionNeeded()
        XCTAssertEqual(next.step, .permission, "an explicit request still lands on the permission step")
    }

    func testExistingUserIsNotShownTheGuide() {
        settings.hasCompletedOnboarding = true
        XCTAssertFalse(OnboardingModel.shouldShowAtLaunch(settings: settings))
        XCTAssertFalse(OnboardingModel.shouldShowAtLaunch(settings: relaunchedModel().settings))
    }

    func testCaptureWithoutPermissionOpensPermissionStep() {
        model.start(at: nil)
        model.finish()
        XCTAssertTrue(settings.hasCompletedOnboarding)
        model.permissionNeeded()
        XCTAssertEqual(model.step, .permission)
        XCTAssertTrue(model.isActive)
    }

    func testSkipPermissionEndsWithoutCompleting() {
        model.start(at: .permission)
        model.skipPermission()
        XCTAssertFalse(model.isActive)
        XCTAssertFalse(settings.hasCompletedOnboarding)
        XCTAssertNil(settings.onboardingStep)
        XCTAssertTrue(OnboardingModel.shouldShowAtLaunch(settings: settings), "for now: it shows again next launch")
    }

    func testFinishClearsTheStoredStep() {
        model.start(at: nil)
        model.finish()
        XCTAssertNil(settings.onboardingStep)
        XCTAssertNil(relaunchedModel().settings.onboardingStep)
        XCTAssertFalse(OnboardingModel.shouldShowAtLaunch(settings: settings))
    }

    func testClosingOnTheLastStepCountsAsDone() {
        model.start(at: .ready)
        model.windowClosed()
        XCTAssertTrue(settings.hasCompletedOnboarding)
        XCTAssertNil(settings.onboardingStep)
    }

    func testAReopenedGuideClosedMidwayDoesNotComeBackAtLaunch() {
        settings.hasCompletedOnboarding = true
        fake.isGranted = true
        model = relaunchedModel()                        // granted before this launch
        model.reopen()
        model.advance()
        XCTAssertEqual(model.step, .defaultTool)
        model.windowClosed()
        XCTAssertNil(model.settings.onboardingStep, "no progress is stored after the first run")
        XCTAssertFalse(OnboardingModel.shouldShowAtLaunch(settings: relaunchedModel().settings))
    }

    func testAStepLeftByAnOlderBuildDoesNotReopenTheGuide() {
        settings.hasCompletedOnboarding = true
        settings.onboardingStep = .defaultTool             // stored by a reopened guide before this fix
        XCTAssertFalse(OnboardingModel.shouldShowAtLaunch(settings: relaunchedModel().settings))
        model.reopen()
        XCTAssertNil(settings.onboardingStep, "cleared the next time the guide opens")
    }

    func testRelaunchAfterTheFirstRunResumesOnce() {
        // The permission was revoked after the first run; a capture opens the guide at that step.
        settings.hasCompletedOnboarding = true
        model.permissionNeeded()
        fake.isGranted = true
        model.refresh()
        XCTAssertTrue(model.needsRelaunch)
        model.willRelaunch()

        let next = relaunchedModel()
        XCTAssertTrue(OnboardingModel.shouldShowAtLaunch(settings: next.settings))
        next.start(at: nil)
        XCTAssertEqual(next.step, .defaultTool)
        next.windowClosed()
        XCTAssertFalse(OnboardingModel.shouldShowAtLaunch(settings: relaunchedModel().settings), "once only")
    }

    func testAnUnfinishedFirstRunStillKeepsItsProgress() {
        model.start(at: nil)
        model.advance()
        model.windowClosed()
        let next = relaunchedModel()
        XCTAssertTrue(OnboardingModel.shouldShowAtLaunch(settings: next.settings))
        next.start(at: nil)
        XCTAssertEqual(next.step, .permission)
    }
}
