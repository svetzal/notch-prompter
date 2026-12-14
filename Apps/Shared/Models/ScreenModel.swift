import AppKit
import NotchPrompterKit
import Observation

/// The display to record with each take, and the permission to record it.
@MainActor
@Observable
final class ScreenModel {

    private(set) var displays: [DisplayInfo] = []
    private(set) var hasAccess = ScreenAccess.isGranted

    /// The display chosen in the window, `nil` for Off. Kept while the
    /// display is disconnected. Choosing one asks for access if it is off.
    var choice: DisplayChoice? {
        didSet {
            defaults.set(choice.flatMap { try? JSONEncoder().encode($0) }, forKey: Self.choiceKey)
            hasAccess = ScreenAccess.isGranted
            if choice != nil, !hasAccess {
                hasAccess = ScreenAccess.request()
            }
        }
    }

    @ObservationIgnored private let defaults: UserDefaults

    private static let choiceKey = "capture.screen"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        choice = defaults.data(forKey: Self.choiceKey).flatMap { try? JSONDecoder().decode(DisplayChoice.self, from: $0) }
        displays = Displays.current()
        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.displays = Displays.current() }
        }
    }

    /// Whether the next take records a display, and what stands in the way.
    var source: ScreenSource {
        ScreenSource(choice: choice, connected: displays.map(\.uuid), hasAccess: hasAccess)
    }

    var displayToRecord: DisplayInfo? {
        guard case .ready(let uuid) = source else { return nil }
        return displays.first { $0.uuid == uuid }
    }

    /// Rechecks permission, for when the person comes back from System Settings.
    func recheckAccess() {
        hasAccess = ScreenAccess.isGranted
    }

    func choose(_ uuid: String?) {
        choice = displays.first { $0.uuid == uuid }.map { DisplayChoice(id: $0.uuid, name: $0.name) }
    }
}
