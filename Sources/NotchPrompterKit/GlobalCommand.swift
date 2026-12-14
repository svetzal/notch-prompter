import Foundation

/// What a shortcut that works from any app can do.
///
/// The raw values are in the saved settings. Add cases; do not rename them.
public enum GlobalCommand: String, CaseIterable, Sendable {
    /// Start a recorded take, cancel its countdown, or stop it.
    case record
    /// Pause the scroll, or let it go on. A recording goes on either way.
    case toggleScroll
    /// Move the script to its next paragraph.
    case nextParagraph
    /// Mark this moment in the take.
    case marker
    /// Show or hide the script.
    case togglePrompter

    public var summary: String {
        switch self {
        case .record: "Record or stop"
        case .toggleScroll: "Pause or resume the scroll"
        case .nextParagraph: "Next paragraph"
        case .marker: "Drop a marker"
        case .togglePrompter: "Show or hide the prompter"
        }
    }

    public var defaultShortcut: GlobalShortcut {
        switch self {
        case .record: GlobalShortcut(controlOptionCommand: 15) // R
        case .toggleScroll: GlobalShortcut(controlOptionCommand: 49) // Space
        case .nextParagraph: GlobalShortcut(controlOptionCommand: 124) // →
        case .marker: GlobalShortcut(controlOptionCommand: 46) // M
        case .togglePrompter: GlobalShortcut(controlOptionCommand: 17) // T
        }
    }
}

/// The shortcut of each ``GlobalCommand``, and whether it is on.
///
/// No two commands share a shortcut, even when one of them is off, so
/// turning a command on never takes a shortcut from another.
public struct GlobalShortcuts: Equatable, Sendable {

    public struct Setting: Equatable, Codable, Sendable {
        public fileprivate(set) var shortcut: GlobalShortcut
        public fileprivate(set) var isOn = true
    }

    /// Only what differs from the defaults.
    private var changes: [GlobalCommand: Setting] = [:]

    public init() {}

    public private(set) subscript(command: GlobalCommand) -> Setting {
        get { changes[command] ?? Setting(shortcut: command.defaultShortcut) }
        set { changes[command] = newValue }
    }

    public mutating func turn(_ command: GlobalCommand, on isOn: Bool) {
        self[command].isOn = isOn
    }

    /// The command that already has `shortcut`, other than `command`.
    public func owner(of shortcut: GlobalShortcut, otherThan command: GlobalCommand) -> GlobalCommand? {
        GlobalCommand.allCases.first { $0 != command && self[$0].shortcut == shortcut }
    }

    /// Gives `command` a new shortcut. Returns `false`, and changes nothing,
    /// when another command has it.
    public mutating func set(_ shortcut: GlobalShortcut, for command: GlobalCommand) -> Bool {
        guard owner(of: shortcut, otherThan: command) == nil else { return false }
        self[command].shortcut = shortcut
        return true
    }
}

extension GlobalShortcuts: Codable {

    /// A command this version does not know is let go, and one that is missing has its default.
    public init(from decoder: any Decoder) throws {
        let saved = try decoder.singleValueContainer().decode([String: Setting].self)
        for (name, setting) in saved {
            if let command = GlobalCommand(rawValue: name) {
                changes[command] = setting
            }
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(Dictionary(uniqueKeysWithValues: changes.map { ($0.key.rawValue, $0.value) }))
    }
}
