import Foundation

/// The display a take records, as the person chose it.
public struct DisplayChoice: Codable, Equatable, Sendable {

    /// The display's UUID, which stays the same across restarts.
    public let id: String
    /// Kept so the window can name a display that is not connected.
    public let name: String

    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }
}

/// Whether the next take records a display, and what stands in the way.
///
/// A missing display is never replaced by another one: the other one may
/// show something the person did not mean to record.
public enum ScreenSource: Equatable, Sendable {
    case off
    /// Ready to record the display with this UUID.
    case ready(String)
    case needsAccess
    case notConnected(String)

    public init(choice: DisplayChoice?, connected: [String], hasAccess: Bool) {
        guard let choice else {
            self = .off
            return
        }
        if !hasAccess {
            self = .needsAccess
        } else if connected.contains(choice.id) {
            self = .ready(choice.id)
        } else {
            self = .notConnected(choice.name)
        }
    }

    /// Whether a take can start. A take never starts without a screen the person asked for.
    public var allowsRecording: Bool {
        switch self {
        case .off, .ready: true
        case .needsAccess, .notConnected: false
        }
    }

    public var notice: CaptureAccess.Notice? {
        switch self {
        case .off, .ready:
            nil
        case .needsAccess:
            CaptureAccess.Notice(
                medium: .screen,
                title: "Screen recording access is off",
                detail: "Turn on Notch Prompter under Screen & System Audio Recording in Privacy & Security, "
                    + "then open the app again. Or set Screen to Off to record the camera alone.",
                canOpenSettings: true
            )
        case .notConnected(let name):
            CaptureAccess.Notice(
                medium: .screen,
                title: "\(name) is not connected",
                detail: "Connect it, choose another display, or set Screen to Off to record the camera alone.",
                canOpenSettings: false
            )
        }
    }
}
