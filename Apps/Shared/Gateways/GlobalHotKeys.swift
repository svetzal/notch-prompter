import Carbon
import NotchPrompterKit

/// Registers key combinations that reach the app whichever app is active.
///
/// This is Carbon's `RegisterEventHotKey`. It needs no Accessibility or
/// Input Monitoring permission, because the app hears only of the
/// combinations it registered and of no other key.
///
/// Each registration is exclusive, which is the only kind that macOS ever
/// refuses. While it lasts, no other app gets the combination.
@MainActor
final class GlobalHotKeys {

    enum RegistrationError: LocalizedError {
        case usedByMacOS
        case usedByAnotherApp
        case refused(OSStatus)

        var errorDescription: String? {
            switch self {
            case .usedByMacOS: "macOS uses it. See Keyboard Shortcuts in System Settings > Keyboard."
            case .usedByAnotherApp: "Another app has it."
            case .refused(let status): "macOS refused it (error \(status))."
            }
        }
    }

    struct Registration {
        fileprivate let id: UInt32
    }

    private struct HotKey {
        let reference: EventHotKeyRef
        let onPress: (TimeInterval) -> Void
        var key = HeldKey()
    }

    /// "ntch", to tell this app's hot keys from those of a library in the same process.
    private static let signature: OSType = 0x6E74_6368

    private var hotKeys: [UInt32: HotKey] = [:]
    private var lastID: UInt32 = 0
    private var eventHandler: EventHandlerRef?

    /// Runs `onPress` at each press of `shortcut`, once however long it is
    /// held. It gets the moment of the press, in seconds on the host clock.
    func register(_ shortcut: GlobalShortcut, onPress: @escaping (TimeInterval) -> Void) throws -> Registration {
        guard !shortcut.isUsed(by: Self.systemShortcuts()) else { throw RegistrationError.usedByMacOS }
        try installEventHandler()
        lastID += 1
        var reference: EventHotKeyRef?
        let status = RegisterEventHotKey(
            UInt32(shortcut.keyCode), shortcut.modifiers.carbonFlags, EventHotKeyID(signature: Self.signature, id: lastID),
            GetEventDispatcherTarget(), OptionBits(kEventHotKeyExclusive), &reference
        )
        guard status != OSStatus(eventHotKeyExistsErr) else { throw RegistrationError.usedByAnotherApp }
        guard status == noErr, let reference else { throw RegistrationError.refused(status) }
        hotKeys[lastID] = HotKey(reference: reference, onPress: onPress)
        return Registration(id: lastID)
    }

    func unregister(_ registration: Registration) {
        guard let hotKey = hotKeys.removeValue(forKey: registration.id) else { return }
        UnregisterEventHotKey(hotKey.reference)
    }

    // MARK: - Events

    /// Installed once, and kept until the app quits. The handler keeps this
    /// object alive, so it can never be called with one that is gone.
    private func installEventHandler() throws {
        guard eventHandler == nil else { return }
        let events = [kEventHotKeyPressed, kEventHotKeyReleased].map {
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0))
        }
        let this = Unmanaged.passRetained(self)
        let status = InstallEventHandler(GetEventDispatcherTarget(), { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            var id = EventHotKeyID()
            let status = GetEventParameter(
                event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                nil, MemoryLayout<EventHotKeyID>.size, nil, &id
            )
            guard status == noErr, id.signature == GlobalHotKeys.signature else { return OSStatus(eventNotHandledErr) }
            let press = GetEventKind(event) == UInt32(kEventHotKeyPressed) ? GetEventTime(event) : nil
            let (gateway, number) = (Unmanaged<GlobalHotKeys>.fromOpaque(context).takeUnretainedValue(), id.id)
            // Carbon delivers its events on the main thread.
            MainActor.assumeIsolated { gateway.hotKey(number, pressedAt: press) }
            return noErr
        }, events.count, events, this.toOpaque(), &eventHandler)
        if status != noErr {
            this.release()
            throw RegistrationError.refused(status)
        }
    }

    /// `press` is `nil` when the key was let go.
    private func hotKey(_ id: UInt32, pressedAt press: TimeInterval?) {
        guard let press else {
            hotKeys[id]?.key.release()
            return
        }
        if hotKeys[id]?.key.press() == true {
            hotKeys[id]?.onPress(press)
        }
    }

    // MARK: - macOS's own shortcuts

    private static func systemShortcuts() -> [SystemShortcut] {
        var list: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&list) == noErr,
              let entries = list?.takeRetainedValue() as? [[String: Any]] else { return [] }
        return entries.compactMap { entry in
            guard let code = entry[kHISymbolicHotKeyCode as String] as? Int, let keyCode = UInt16(exactly: code),
                  let flags = entry[kHISymbolicHotKeyModifiers as String] as? Int else { return nil }
            return SystemShortcut(
                keyCode: keyCode,
                modifiers: KeyModifiers(carbonFlags: flags),
                holdsFunctionKey: flags & kEventKeyModifierFnMask != 0,
                isEnabled: entry[kHISymbolicHotKeyEnabled as String] as? Bool ?? false
            )
        }
    }
}

extension KeyModifiers {

    private static let carbonPairs: [(KeyModifiers, Int)] = [
        (.command, cmdKey), (.shift, shiftKey), (.option, optionKey), (.control, controlKey)
    ]

    fileprivate init(carbonFlags flags: Int) {
        self = Self.carbonPairs.reduce(into: []) { if flags & $1.1 != 0 { $0.insert($1.0) } }
    }

    fileprivate var carbonFlags: UInt32 {
        Self.carbonPairs.reduce(0) { contains($1.0) ? $0 | UInt32($1.1) : $0 }
    }
}
