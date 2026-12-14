/// A key combination that works whichever app is active.
///
/// It always holds ⌃, ⌥, or ⌘. The app takes the combination away from every
/// other app, so a bare key, or one with only Shift, would stop people typing.
public struct GlobalShortcut: Hashable, Sendable {

    /// The key's position, as macOS numbers it. The character on it depends on the keyboard layout.
    public let keyCode: UInt16
    public let modifiers: KeyModifiers

    /// `nil` without ⌃, ⌥, or ⌘.
    public init?(keyCode: UInt16, modifiers: KeyModifiers) {
        guard !modifiers.isDisjoint(with: [.control, .option, .command]) else { return nil }
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    /// One of the app's own defaults, which all hold ⌃⌥⌘.
    init(controlOptionCommand keyCode: UInt16) {
        self.keyCode = keyCode
        modifiers = [.control, .option, .command]
    }

    /// The shortcut as a menu shows it, for example "⌃⌥⌘R". `character` is
    /// what the key types on the current keyboard layout.
    public func label(character: String?) -> String {
        modifiers.symbols + (Self.namedKeys[keyCode] ?? character?.uppercased() ?? "Key \(keyCode)")
    }

    /// Keys that type no character of their own, or one that cannot be seen.
    private static let namedKeys: [UInt16: String] = [
        36: "↩", 48: "⇥", 49: "Space", 51: "⌫", 53: "Esc", 76: "⌤"
    ].merging(functionKeys) { named, _ in named }

    /// Keys that macOS always reports as if Fn were held with them.
    private static let functionKeys: [UInt16: String] = [
        123: "←", 124: "→", 125: "↓", 126: "↑", 115: "Home", 119: "End", 116: "Page Up", 121: "Page Down",
        117: "⌦", 114: "Help",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8", 101: "F9", 109: "F10",
        103: "F11", 111: "F12", 105: "F13", 107: "F14", 113: "F15", 106: "F16", 64: "F17", 79: "F18", 80: "F19", 90: "F20"
    ]

    /// Whether macOS keeps this combination for itself.
    ///
    /// macOS registers such a combination without an error and then never
    /// delivers it, so the app has to look.
    public func isUsed(by system: [SystemShortcut]) -> Bool {
        system.contains {
            $0.isEnabled && $0.keyCode == keyCode && $0.modifiers == modifiers
                && (!$0.holdsFunctionKey || Self.functionKeys[keyCode] != nil)
        }
    }
}

extension GlobalShortcut: Codable {

    private enum CodingKeys: String, CodingKey {
        case keyCode, modifiers
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let shortcut = Self(
            keyCode: try container.decode(UInt16.self, forKey: .keyCode),
            modifiers: try container.decode(KeyModifiers.self, forKey: .modifiers)
        )
        guard let shortcut else {
            throw DecodingError.dataCorruptedError(forKey: .modifiers, in: container, debugDescription: "needs ⌃, ⌥, or ⌘")
        }
        self = shortcut
    }
}

/// A combination in System Settings > Keyboard > Keyboard Shortcuts.
public struct SystemShortcut: Equatable, Sendable {

    public let keyCode: UInt16
    public let modifiers: KeyModifiers
    /// Fn is part of it, or the key is one that always reports Fn.
    public let holdsFunctionKey: Bool
    public let isEnabled: Bool

    public init(keyCode: UInt16, modifiers: KeyModifiers, holdsFunctionKey: Bool, isEnabled: Bool) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.holdsFunctionKey = holdsFunctionKey
        self.isEnabled = isEnabled
    }
}

/// Tells a new press of a key from one that is still held down.
public struct HeldKey: Equatable, Sendable {

    private var isDown = false

    public init() {}

    /// Returns whether this is a new press, which is the only kind that counts.
    public mutating func press() -> Bool {
        defer { isDown = true }
        return !isDown
    }

    public mutating func release() {
        isDown = false
    }
}
