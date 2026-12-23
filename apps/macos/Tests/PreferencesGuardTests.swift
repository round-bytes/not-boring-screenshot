import KeyboardShortcuts
import XCTest
@testable import NotBoringScreenshot

/// The tests run inside the app, so `UserDefaults.standard` is the app's
/// own preferences: a person's shortcuts and settings.
@MainActor
final class PreferencesGuardTests: XCTestCase {
    /// Read from the preferences system, past `UserDefaults`.
    private func stored(_ key: String) -> CFPropertyList? {
        let app = Bundle.main.bundleIdentifier! as CFString
        CFPreferencesAppSynchronize(app)
        return CFPreferencesCopyValue(key as CFString, app, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
    }

    func testTheSuiteDoesNotWriteTheAppsPreferences() throws {
        guard PreferencesGuard.isInstalled else { return XCTFail("nothing keeps the suite out of the app's preferences") }
        let defaults = UserDefaults.standard
        let key = "nbsProbe-\(UUID().uuidString)"
        defer { defaults.removeObject(forKey: key) }
        let writes: [(String, () -> Void, (Any?) -> Bool)] = [
            ("object", { defaults.set("text", forKey: key) }, { $0 as? String == "text" }),
            ("bool", { defaults.set(true, forKey: key) }, { $0 as? Bool == true }),
            ("integer", { defaults.set(7, forKey: key) }, { $0 as? Int == 7 }),
            ("double", { defaults.set(1.5, forKey: key) }, { $0 as? Double == 1.5 }),
            ("float", { defaults.set(Float(2.5), forKey: key) }, { $0 as? Float == 2.5 }),
            ("url", { defaults.set(URL(string: "https://example.com")!, forKey: key) }, { $0 != nil }),
        ]
        for (kind, write, isRight) in writes {
            write()
            XCTAssertTrue(isRight(defaults.object(forKey: key)), "\(kind): the suite reads what it wrote")
            XCTAssertNil(stored(key), "\(kind): and the app's preferences do not have it")
        }
        defaults.removeObject(forKey: key)
        XCTAssertNil(defaults.object(forKey: key))
    }

    /// A shortcut's default is stored the first time its name is used, and
    /// setting one stores it: both end in the guard.
    func testShortcutsAreKeptOutToo() throws {
        guard PreferencesGuard.isInstalled else { return XCTFail("nothing keeps the suite out of the app's preferences") }
        XCTAssertNotNil(KeyboardShortcuts.Name.captureArea.initialShortcut)
        XCTAssertTrue(PreferencesGuard.writtenKeys.contains("KeyboardShortcuts_captureArea"))
        let name = KeyboardShortcuts.Name("nbsProbe\(UUID().uuidString.prefix(8))")
        KeyboardShortcutsStore().setShortcut(.init(.f19, modifiers: [.command, .option, .control]), for: name)
        XCTAssertNotNil(KeyboardShortcutsStore().shortcut(for: name))
        XCTAssertNil(stored("KeyboardShortcuts_\(name.rawValue)"))
        KeyboardShortcutsStore().setShortcut(nil, for: name)
    }

    /// Tests see an app that was never used, whatever this Mac has stored.
    func testStoredPreferencesAreNotSeen() throws {
        guard PreferencesGuard.isInstalled else { return XCTFail("nothing keeps the suite out of the app's preferences") }
        let own = UserDefaults.standard.persistentDomain(forName: Bundle.main.bundleIdentifier!) ?? [:]
        for key in own.keys where !PreferencesGuard.writtenKeys.contains(key) {
            XCTAssertNil(UserDefaults.standard.object(forKey: key), key)
        }
    }
}
