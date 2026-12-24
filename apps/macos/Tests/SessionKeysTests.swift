import AppKit
import Carbon.HIToolbox
import XCTest
@testable import NotBoringScreenshot

/// Which keys of the keyboard type a shortcut, for the system-wide ones.
final class KeyLayoutTests: XCTestCase {
    /// A made-up keyboard: the key codes and what they type.
    private func typed(_ code: Int, _ shift: Bool) -> String? {
        let plain = [36: "\r", 76: "\u{3}", 49: " ", 5: "g", 18: "1", 83: "1", 40: "K"]
        return shift ? [18: "!", 5: "G"][code] : plain[code]
    }

    func testEveryKeyThatTypesIt() {
        func codes(_ shortcut: LocalShortcut) -> [Int] { KeyLayout.codes(for: shortcut, typed: typed) }
        XCTAssertEqual(codes(LocalShortcut(key: "\r")), [36, 76], "Enter too, as in the app")
        XCTAssertEqual(codes(LocalShortcut(key: " ")), [49])
        XCTAssertEqual(codes(LocalShortcut(key: "g", modifiers: [.command, .shift])), [5])
        XCTAssertEqual(codes(LocalShortcut(key: "1", modifiers: .command)), [18, 83], "the keypad's too")
        XCTAssertEqual(codes(LocalShortcut(key: "!", modifiers: .shift)), [18])
        XCTAssertEqual(codes(LocalShortcut(key: "k")), [40])
        XCTAssertEqual(codes(LocalShortcut(key: "é")), [], "not on this keyboard")
    }

    func testThisMacsKeyboard() {
        // Some layouts know an Enter of old portables too.
        XCTAssertTrue(Set(KeyLayout.codes(for: LocalShortcut(key: "\r"))).isSuperset(of: [kVK_Return, kVK_ANSI_KeypadEnter]))
        XCTAssertEqual(KeyLayout.codes(for: LocalShortcut(key: " ")), [kVK_Space])
        XCTAssertEqual(KeyLayout.carbonModifiers([.command, .shift, .option, .control]), cmdKey | shiftKey | optionKey | controlKey)
        XCTAssertEqual(KeyLayout.carbonModifiers([]), 0)
    }
}

/// Two holders of system-wide keys at once: the capture shortcuts with
/// Control added, and those of a scrolling capture.
@MainActor
final class ChordHotKeysTests: XCTestCase {
    /// What the system sends when hot key `id` of `signature` is pressed,
    /// sent inside this process only.
    private func press(_ signature: OSType, _ id: UInt32) throws -> OSStatus {
        var event: EventRef?
        XCTAssertEqual(CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kEventHotKeyPressed), 0, 0, &event), noErr)
        let press = try XCTUnwrap(event)
        defer { ReleaseEvent(press) }
        var key = EventHotKeyID(signature: signature, id: id)
        SetEventParameter(press, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), MemoryLayout<EventHotKeyID>.size, &key)
        return SendEventToEventTarget(press, GetEventDispatcherTarget())
    }

    func testEachHearsOnlyItsOwnKeys() async throws {
        let first = CarbonChordHotKeys(signature: 0x5445_5331), second = CarbonChordHotKeys(signature: 0x5445_5332)
        defer { first.register([]); second.register([]) }
        var heard: [String] = []
        let odd = controlKey | optionKey | shiftKey | cmdKey
        first.register([(kVK_F19, odd, { heard.append("first") })])
        second.register([(kVK_F20, odd, { heard.append("second") })])
        XCTAssertEqual(try press(0x5445_5331, 1), noErr); XCTAssertEqual(try press(0x5445_5332, 1), noErr)
        await eventually("not heard") { heard.count == 2 }
        XCTAssertEqual(heard, ["first", "second"])
        XCTAssertNotEqual(try press(0x5445_5331, 9), noErr, "one it does not know is left to others")
    }

    func testTheAppsHoldersHaveSignaturesOfTheirOwn() {
        XCTAssertNotEqual(CarbonChordHotKeys.controlCopySignature, CarbonChordHotKeys.scrollingSignature)
    }
}
