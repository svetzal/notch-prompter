import AppKit
import NotchPrompterKit
import Observation
import os

/// The shortcuts that work from any app: their settings, and their
/// registration with macOS.
@MainActor
@Observable
final class GlobalShortcutModel {

    private(set) var settings: GlobalShortcuts {
        didSet { defaults.set(try? JSONEncoder().encode(settings), forKey: Self.key) }
    }
    /// Why a shortcut that is on does not work.
    private var failures: [GlobalCommand: String] = [:]
    /// Why the last change to a shortcut was refused. The one before it still stands.
    private var refusals: [GlobalCommand: String] = [:]
    /// The command whose new shortcut is being typed.
    private(set) var capturing: GlobalCommand?
    private(set) var capture = ShortcutCapture()

    /// The commands that can do something now. Only their shortcuts are
    /// registered, so that other apps have the rest.
    @ObservationIgnored var available: Set<GlobalCommand> = [] {
        didSet { registerAvailable() }
    }

    /// Read by every label, so that they follow a change of keyboard layout.
    private var layoutChanges = 0

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let hotKeys = GlobalHotKeys()
    @ObservationIgnored private let keyMonitor = ShortcutKeyMonitor()
    @ObservationIgnored private var registrations: [GlobalCommand: GlobalHotKeys.Registration] = [:]
    @ObservationIgnored private var onPress: (GlobalCommand, TimeInterval) -> Void = { _, _ in }

    private static let key = "globalShortcuts"
    private static let log = Logger(subsystem: "com.mojility.notch-prompter", category: "shortcuts")

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        settings = defaults.data(forKey: Self.key)
            .flatMap { try? JSONDecoder().decode(GlobalShortcuts.self, from: $0) } ?? GlobalShortcuts()
        // Keys typed in another app never arrive here, so there is nothing left to wait for.
        NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.cancelCapture() }
        }
        DistributedNotificationCenter.default().addObserver(
            forName: KeyboardLayout.didChange, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.layoutChanges += 1 }
        }
    }

    /// Starts to listen. `onPress` gets each press, and its moment on the host
    /// clock, whichever app is active.
    /// Tries every shortcut once, so that one which cannot work says so now
    /// and not in the middle of a take.
    func start(available: Set<GlobalCommand>, onPress: @escaping (GlobalCommand, TimeInterval) -> Void) {
        self.onPress = onPress
        GlobalCommand.allCases.forEach(tryOut)
        self.available = available
    }

    /// What to say beside a command's setting.
    func problem(with command: GlobalCommand) -> String? {
        refusals[command] ?? failures[command]
    }

    // MARK: - Labels

    func label(for command: GlobalCommand) -> String {
        label(of: settings[command].shortcut)
    }

    func label(of shortcut: GlobalShortcut) -> String {
        _ = layoutChanges
        return shortcut.label(character: KeyboardLayout.character(for: shortcut.keyCode))
    }

    /// For the end of a list of keys in a tooltip. Empty when the shortcut does not work.
    func hint(for command: GlobalCommand) -> String {
        settings[command].isOn && failures[command] == nil ? ", or \(label(for: command)) from any app" : ""
    }

    // MARK: - Changing the settings

    func turn(_ command: GlobalCommand, on isOn: Bool) {
        refusals[command] = nil
        settings.turn(command, on: isOn)
        tryOut(command)
        registerAvailable()
    }

    func restoreDefault(of command: GlobalCommand) {
        change(command, to: command.defaultShortcut)
        registerAvailable()
    }

    /// Waits for a new shortcut. Until it is typed, no shortcut works, so
    /// the old one cannot act when the person types it.
    func startCapture(for command: GlobalCommand) {
        unregisterAll()
        refusals[command] = nil
        capture = ShortcutCapture()
        capturing = command
        keyMonitor.start { [weak self] in self?.handle($0) }
    }

    func cancelCapture() {
        guard capturing != nil else { return }
        endCapture()
        registerAvailable()
    }

    private func handle(_ event: ShortcutKeyMonitor.KeyEvent) {
        guard let command = capturing else { return }
        let outcome = switch event {
        case .keyDown(let keyCode, let modifiers): capture.keyDown(keyCode, modifiers: modifiers)
        case .keyUp(let keyCode): capture.keyUp(keyCode)
        case .modifiers(let modifiers): capture.modifiersChanged(to: modifiers)
        }
        switch outcome {
        case .waiting:
            break
        case .cancelled:
            cancelCapture()
        case .captured(let shortcut):
            endCapture()
            change(command, to: shortcut)
            registerAvailable()
        }
    }

    private func endCapture() {
        keyMonitor.stop()
        capturing = nil
    }

    /// Gives `command` a shortcut that macOS and the other commands let it have, or says why not.
    private func change(_ command: GlobalCommand, to shortcut: GlobalShortcut) {
        unregisterAll()
        refusals[command] = nil
        if let owner = settings.owner(of: shortcut, otherThan: command) {
            return refuse(shortcut, for: command, because: "“\(owner.summary)” has it.")
        }
        do {
            try tryOut(shortcut)
        } catch {
            return refuse(shortcut, for: command, because: error.localizedDescription)
        }
        failures[command] = nil
        _ = settings.set(shortcut, for: command)
    }

    private func refuse(_ shortcut: GlobalShortcut, for command: GlobalCommand, because reason: String) {
        refusals[command] = "\(label(of: shortcut)) cannot be used. \(reason)"
    }

    // MARK: - Registration

    /// Makes the registrations match what can do something now. A shortcut
    /// that stays registered is not touched, so that one which is held down
    /// is still known to be held.
    private func registerAvailable() {
        let wanted = capturing == nil ? available.filter { settings[$0].isOn } : []
        for (command, registration) in registrations where !wanted.contains(command) {
            hotKeys.unregister(registration)
            registrations[command] = nil
        }
        for command in wanted where registrations[command] == nil {
            do {
                registrations[command] = try hotKeys.register(settings[command].shortcut) { [weak self] in
                    self?.onPress(command, $0)
                }
                failures[command] = nil
            } catch {
                failed(command, error)
            }
        }
    }

    /// Finds out whether a command's shortcut can be registered, for a
    /// command that may not need it until later.
    private func tryOut(_ command: GlobalCommand) {
        failures[command] = nil
        guard settings[command].isOn, registrations[command] == nil else { return }
        do {
            try tryOut(settings[command].shortcut)
        } catch {
            failed(command, error)
        }
    }

    private func tryOut(_ shortcut: GlobalShortcut) throws {
        hotKeys.unregister(try hotKeys.register(shortcut) { _ in })
    }

    private func failed(_ command: GlobalCommand, _ error: any Error) {
        failures[command] = "\(label(for: command)) does not work. \(error.localizedDescription)"
        Self.log.error("""
            The shortcut for \(command.rawValue, privacy: .public) was not registered: \
            \(error.localizedDescription, privacy: .public)
            """)
    }

    private func unregisterAll() {
        registrations.values.forEach(hotKeys.unregister)
        registrations = [:]
    }
}
