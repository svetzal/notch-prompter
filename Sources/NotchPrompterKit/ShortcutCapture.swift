/// Reads the new shortcut that a person types in the settings.
///
/// The shortcut counts when its keys are let go, not when they go down.
/// Otherwise the keys would still be down when the app starts to listen for
/// them, and the press that chose the shortcut could also use it.
public struct ShortcutCapture: Equatable, Sendable {

    public enum Outcome: Equatable, Sendable {
        case waiting
        case cancelled
        case captured(GlobalShortcut)
    }

    private static let escape: UInt16 = 53

    /// What has been typed and is still held down.
    public private(set) var typed: GlobalShortcut?
    /// The last key had none of ⌃, ⌥, and ⌘ with it, so it cannot be used.
    public private(set) var needsModifier = false

    public init() {}

    public mutating func keyDown(_ keyCode: UInt16, modifiers: KeyModifiers) -> Outcome {
        // A key that repeats while it is held, or a second key, changes nothing.
        guard typed == nil else { return .waiting }
        if keyCode == Self.escape, modifiers.isEmpty { return .cancelled }
        typed = GlobalShortcut(keyCode: keyCode, modifiers: modifiers)
        needsModifier = typed == nil
        return .waiting
    }

    public mutating func keyUp(_ keyCode: UInt16) -> Outcome {
        guard let typed, typed.keyCode == keyCode else { return .waiting }
        return .captured(typed)
    }

    /// Once a modifier is let go, the key alone can no longer be the shortcut.
    public mutating func modifiersChanged(to modifiers: KeyModifiers) -> Outcome {
        guard let typed, !modifiers.isSuperset(of: typed.modifiers) else { return .waiting }
        return .captured(typed)
    }
}
