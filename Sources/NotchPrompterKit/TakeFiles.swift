import Foundation

/// Where a take's files go, as names in the recordings folder.
///
/// A take of the camera alone is one movie, with a `<name>.take.json` beside
/// it when it has markers. A take with the screen is a
/// folder with the same name, without the extension, that holds both movies
/// and `take.json`.
public struct TakeFiles: Equatable, Sendable {

    public static let camera = "camera.mov"
    public static let screen = "screen.mov"
    public static let manifest = "take.json"
    /// Replaces a movie's extension. It does not end in `.mov`, so nothing takes it for a take.
    static let sidecarSuffix = ".take.json"

    /// The movie or the folder, in the recordings folder.
    public let name: String
    public let isFolder: Bool

    /// The files for a take whose movie would be called `movieName`, with
    /// `existing` the names already in the recordings folder.
    public init(movieName: String, recordsScreen: Bool, existing: Set<String>) {
        isFolder = recordsScreen
        if recordsScreen {
            name = RecordingNaming.uniqueFileName((movieName as NSString).deletingPathExtension, existing: existing)
        } else {
            // A manifest whose movie was moved away still holds its name, so no other take's markers replace it.
            let held = existing.filter { $0.lowercased().hasSuffix(Self.sidecarSuffix) }
                .map { "\($0.dropLast(Self.sidecarSuffix.count)).\(RecordingNaming.fileExtension)" }
            name = RecordingNaming.uniqueFileName(movieName, existing: existing.union(held))
        }
    }

    /// The take's manifest, relative to the recordings folder.
    public var manifestPath: String {
        isFolder ? "\(name)/\(Self.manifest)" : (name as NSString).deletingPathExtension + Self.sidecarSuffix
    }

    /// Whether the take has `manifest` on disk. A movie alone says enough
    /// about itself, so it gets one only for its markers.
    public func keeps(_ manifest: TakeManifest) -> Bool {
        isFolder || manifest.markers != nil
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
