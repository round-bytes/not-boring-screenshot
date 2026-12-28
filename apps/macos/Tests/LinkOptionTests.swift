import XCTest
@testable import NotBoringScreenshot

/// The expiry and password of Not Boring Cloud links.
@MainActor
final class LinkOptionTests: XCTestCase {
    private var defaults: UserDefaults!
    private let suite = "LinkOptionTests"

    override func setUp() async throws {
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
    }

    private func model(_ settings: AppSettings, _ secrets: SecretStore) -> CloudSettingsModel {
        CloudSettingsModel(drive: FakeDriveAccount(), cloud: CloudService(settings: settings, secrets: secrets),
                           settings: settings, secrets: secrets)
    }

    func testLinksNeitherExpireNorAskForAPasswordUnlessChosen() {
        let settings = AppSettings(defaults: defaults)
        XCTAssertEqual(settings.cloudLinkExpiry, .never)
        XCTAssertNil(settings.cloudLinkExpiry.seconds)
        XCTAssertFalse(settings.cloudLinkHasPassword)
    }

    func testTheChosenExpiryIsKept() {
        let settings = AppSettings(defaults: defaults)
        model(settings, MemorySecretStore()).linkExpiry = .week
        XCTAssertEqual(AppSettings(defaults: defaults).cloudLinkExpiry, .week)
        XCTAssertEqual(AppSettings(defaults: defaults).cloudLinkExpiry.seconds, 604_800)
    }

    func testThePasswordGoesToTheKeychainAndNotToTheSettings() async {
        let settings = AppSettings(defaults: defaults), secrets = MemorySecretStore()
        let model = model(settings, secrets)
        model.linkPassword = "open sesame"
        await model.saveLinkPassword()
        XCTAssertEqual(secrets.get(key: CloudService.linkPasswordKey), "open sesame")
        XCTAssertTrue(model.hasLinkPassword)
        XCTAssertEqual(model.linkPassword, "")
        XCTAssertFalse(defaults.dictionaryRepresentation().values.contains { "\($0)".contains("open sesame") })

        await model.saveLinkPassword()
        XCTAssertNil(secrets.get(key: CloudService.linkPasswordKey))
        XCTAssertFalse(model.hasLinkPassword)
    }

    func testAnUploadFailsRatherThanGoOutOpenWhenThePasswordCannotBeRead() async throws {
        let settings = AppSettings(defaults: defaults)
        settings.cloudServerURL = "http://127.0.0.1:1"
        settings.cloudLinkHasPassword = true
        let cloud = CloudService(settings: settings, secrets: MemorySecretStore())
        let file = UploadFile(url: URL(fileURLWithPath: "/nonexistent.png"), name: "a.png", mimeType: "image/png")
        do {
            _ = try await cloud.upload(file, makePublic: true, progress: { _ in }, cancel: CancelToken())
            XCTFail("uploaded")
        } catch CloudError.Store {
        }
    }
}
