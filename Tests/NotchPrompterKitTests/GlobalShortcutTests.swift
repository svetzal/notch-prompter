import Foundation
import Testing
@testable import NotchPrompterKit

private func shortcut(_ keyCode: UInt16, _ modifiers: KeyModifiers) throws -> GlobalShortcut {
    try #require(GlobalShortcut(keyCode: keyCode, modifiers: modifiers))
}

@Suite("Global shortcut")
struct GlobalShortcutTests {

    @Test("needs ⌃, ⌥, or ⌘", arguments: [
        ([], false), (.shift, false), (.control, true), (.option, true), (.command, true), ([.shift, .option], true)
    ] as [(KeyModifiers, Bool)])
    func modifiers(modifiers: KeyModifiers, isAllowed: Bool) {
        #expect((GlobalShortcut(keyCode: 15, modifiers: modifiers) != nil) == isAllowed)
    }

    @Test("shows the modifiers in menu order, and the key as the keyboard layout has it")
    func labels() throws {
        #expect(GlobalCommand.record.defaultShortcut.label(character: "r") == "⌃⌥⌘R")
        #expect(try shortcut(15, [.command, .shift]).label(character: "p") == "⇧⌘P")
        #expect(try shortcut(124, .control).label(character: "\u{1D}") == "⌃→")
        #expect(try shortcut(49, .option).label(character: " ") == "⌥Space")
        #expect(try shortcut(200, .option).label(character: nil) == "⌥Key 200")
    }

    @Test("knows a combination that macOS keeps for itself")
    func systemShortcuts() throws {
        func system(_ keyCode: UInt16, holdsFn: Bool = false, isEnabled: Bool = true) -> [SystemShortcut] {
            [SystemShortcut(keyCode: keyCode, modifiers: .control, holdsFunctionKey: holdsFn, isEnabled: isEnabled)]
        }
        let letter = try shortcut(15, .control)
        #expect(letter.isUsed(by: system(15)))
        #expect(!letter.isUsed(by: system(15, isEnabled: false)))
        #expect(!letter.isUsed(by: system(16)))
        #expect(try !shortcut(15, [.control, .option]).isUsed(by: system(15)))
        // fn⌃R is another combination than ⌃R, but an arrow key always says that Fn is held.
        #expect(!letter.isUsed(by: system(15, holdsFn: true)))
        #expect(try shortcut(123, .control).isUsed(by: system(123, holdsFn: true)))
    }

    @Test("a key that is held down counts once, until it is let go")
    func heldKey() {
        var key = HeldKey()
        #expect(key.press() == true)
        #expect(key.press() == false)
        #expect(key.press() == false)
        key.release()
        #expect(key.press() == true)
    }
}

@Suite("Typing a new shortcut")
struct ShortcutCaptureTests {

    @Test("the shortcut counts when its key is let go, and repeats of the held key change nothing")
    func keyUp() throws {
        var capture = ShortcutCapture()
        #expect(capture.keyDown(17, modifiers: [.control, .option]) == .waiting)
        #expect(capture.keyDown(17, modifiers: [.control, .option]) == .waiting)
        #expect(capture.typed == (try shortcut(17, [.control, .option])))
        #expect(capture.keyUp(3) == .waiting)
        #expect(capture.keyUp(17) == .captured(try shortcut(17, [.control, .option])))
    }

    @Test("letting go of a modifier first counts too")
    func modifiersFirst() throws {
        var capture = ShortcutCapture()
        #expect(capture.modifiersChanged(to: [.control, .option]) == .waiting)
        _ = capture.keyDown(17, modifiers: [.control, .option])
        #expect(capture.modifiersChanged(to: [.control, .option, .shift]) == .waiting)
        #expect(capture.modifiersChanged(to: .control) == .captured(try shortcut(17, [.control, .option])))
    }

    @Test("a key without ⌃, ⌥, or ⌘ is refused, and the next try can still work")
    func needsModifier() {
        var capture = ShortcutCapture()
        #expect(capture.keyDown(17, modifiers: .shift) == .waiting)
        #expect(capture.needsModifier)
        #expect(capture.keyUp(17) == .waiting)
        #expect(capture.keyDown(17, modifiers: .command) == .waiting)
        #expect(!capture.needsModifier)
        #expect(capture.typed != nil)
    }

    @Test("Esc alone cancels; with a modifier it is a shortcut")
    func escape() {
        var capture = ShortcutCapture()
        #expect(capture.keyDown(53, modifiers: []) == .cancelled)
        #expect(capture.keyDown(53, modifiers: .option) == .waiting)
        #expect(capture.typed != nil)
    }
}

@Suite("Global shortcut settings")
struct GlobalShortcutSettingsTests {

    @Test("every command has a default, and no two share one")
    func defaults() {
        let settings = GlobalShortcuts()
        #expect(Set(GlobalCommand.allCases.map { settings[$0].shortcut }).count == GlobalCommand.allCases.count)
        #expect(GlobalCommand.allCases.allSatisfy { settings[$0].isOn && !$0.summary.isEmpty })
    }

    @Test("the defaults are ⌃⌥⌘ with R, Space, →, M, and T", arguments: [
        (GlobalCommand.record, 15, "⌃⌥⌘R"), (.toggleScroll, 49, "⌃⌥⌘Space"),
        (.nextParagraph, 124, "⌃⌥⌘→"), (.marker, 46, "⌃⌥⌘M"),
        (.togglePrompter, 17, "⌃⌥⌘T")
    ] as [(GlobalCommand, UInt16, String)])
    func defaultKeys(command: GlobalCommand, keyCode: UInt16, label: String) {
        #expect(command.defaultShortcut.keyCode == keyCode)
        // On a US keyboard.
        #expect(command.defaultShortcut.label(character: label.suffix(1).lowercased()) == label)
    }

    @Test("a shortcut that another command has is refused, even when that command is off")
    func duplicates() {
        var settings = GlobalShortcuts()
        settings.turn(.togglePrompter, on: false)
        let before = settings
        let taken = GlobalCommand.togglePrompter.defaultShortcut
        #expect(settings.owner(of: taken, otherThan: .record) == .togglePrompter)
        #expect(settings.owner(of: taken, otherThan: .togglePrompter) == nil)
        #expect(settings.set(taken, for: .record) == false)
        #expect(settings == before)
    }

    @Test("a default can be restored only while no other command has it")
    func restoreTakenDefault() throws {
        var settings = GlobalShortcuts()
        _ = settings.set(try shortcut(3, .control), for: .record)
        #expect(settings.set(GlobalCommand.record.defaultShortcut, for: .togglePrompter) == true)
        #expect(settings.set(GlobalCommand.record.defaultShortcut, for: .record) == false)
    }

    @Test("a command keeps its shortcut while it is off")
    func turnOff() throws {
        var settings = GlobalShortcuts()
        let custom = try shortcut(3, .control)
        #expect(settings.set(custom, for: .record) == true)
        settings.turn(.record, on: false)
        #expect(!settings[.record].isOn)
        #expect(settings[.record].shortcut == custom)
        settings.turn(.record, on: true)
        #expect(settings[.record] == .init(shortcut: custom))
    }

    @Test("settings read back as they were saved")
    func roundTrip() throws {
        var settings = GlobalShortcuts()
        _ = settings.set(try shortcut(3, [.control, .shift]), for: .record)
        settings.turn(.record, on: false)
        let saved = try JSONEncoder().encode(settings)
        #expect(try JSONDecoder().decode(GlobalShortcuts.self, from: saved) == settings)
    }

    @Test("a command from a later version is ignored, and a bare key in the file is refused")
    func decoding() throws {
        func read(_ json: String) throws -> GlobalShortcuts {
            try JSONDecoder().decode(GlobalShortcuts.self, from: Data(json.utf8))
        }
        let setting = #"{"isOn": true, "shortcut": {"keyCode": 3, "modifiers": 8}}"#
        #expect(try read("{\"later\": \(setting)}") == GlobalShortcuts())
        #expect(throws: DecodingError.self) {
            try read(#"{"record": {"isOn": true, "shortcut": {"keyCode": 3, "modifiers": 2}}}"#)
        }
    }
}
