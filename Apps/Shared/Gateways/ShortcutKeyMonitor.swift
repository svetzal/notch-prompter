import AppKit
import NotchPrompterKit

/// Delivers the app's own key events while a shortcut is being typed in the
/// settings, before menus and views see them.
@MainActor
final class ShortcutKeyMonitor {

    enum KeyEvent {
        case keyDown(UInt16, KeyModifiers)
        case keyUp(UInt16)
        case modifiers(KeyModifiers)
    }

    private var monitor: Any?

    func start(handler: @escaping @MainActor (KeyEvent) -> Void) {
        stop()
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .flagsChanged]) { event in
            let modifiers = KeyModifiers(event.modifierFlags)
            let keyEvent: KeyEvent = switch event.type {
            case .keyDown: .keyDown(event.keyCode, modifiers)
            case .keyUp: .keyUp(event.keyCode)
            default: .modifiers(modifiers)
            }
            MainActor.assumeIsolated { handler(keyEvent) }
            return event.type == .flagsChanged ? event : nil
        }
    }

    func stop() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
        }
        monitor = nil
    }
}
