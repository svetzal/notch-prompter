/// Modifier keys held with a key press.
public struct KeyModifiers: OptionSet, Hashable, Codable, Sendable {

    public let rawValue: Int

    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let command = KeyModifiers(rawValue: 1 << 0)
    public static let shift = KeyModifiers(rawValue: 1 << 1)
    public static let option = KeyModifiers(rawValue: 1 << 2)
    public static let control = KeyModifiers(rawValue: 1 << 3)

    /// The symbols in the order that macOS menus show them, for example "⌃⌥⌘".
    public var symbols: String {
        let all: [(KeyModifiers, String)] = [(.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")]
        return all.filter { contains($0.0) }.map(\.1).joined()
    }
}
