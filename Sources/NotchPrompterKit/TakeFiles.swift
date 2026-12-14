import Foundation

/// Where a take's files go, as names in the recordings folder.
///
/// A take of the camera alone is one movie. A take with the screen is a
/// folder with the same name, without the extension, that holds both movies
/// and `take.json`.
public struct TakeFiles: Equatable, Sendable {

    public static let camera = "camera.mov"
    public static let screen = "screen.mov"
    public static let manifest = "take.json"

    /// The movie or the folder, in the recordings folder.
    public let name: String
    public let isFolder: Bool

    /// The files for a take whose movie would be called `movieName`, with
    /// `existing` the names already in the recordings folder.
    public init(movieName: String, recordsScreen: Bool, existing: Set<String>) {
        isFolder = recordsScreen
        let name = recordsScreen ? (movieName as NSString).deletingPathExtension : movieName
        self.name = RecordingNaming.uniqueFileName(name, existing: existing)
    }

    /// The camera's movie, relative to the recordings folder.
    public var cameraPath: String {
        isFolder ? "\(name)/\(Self.camera)" : name
    }

    /// The clean-up steps for a folder in the recordings folder that holds
    /// `names`. Only a take's own camera files count; anything else in there
    /// is the person's.
    public static func interruptedCleanUps(inFolderHolding names: Set<String>) -> [VoiceCleanUpFiles.SweepStep] {
        guard names.contains(manifest) else { return [] }
        return VoiceCleanUpFiles.interruptedCleanUps(in: names.intersection([
            camera, VoiceCleanUpFiles.originalName(for: camera), VoiceCleanUpFiles.workingName(for: camera)
        ]))
    }
}
