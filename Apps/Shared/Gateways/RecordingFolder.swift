import Foundation
import NotchPrompterKit

/// Where takes are saved: `~/Movies/Notch Prompter/`.
enum RecordingFolder {

    static var url: URL {
        URL.moviesDirectory.appending(path: "Notch Prompter", directoryHint: .isDirectory)
    }

    /// Makes room for a take whose movie would be called `movieName`.
    static func prepareTake(movieName: String, recordsScreen: Bool) throws -> RecordedTake {
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: url, withIntermediateDirectories: true)
        let existing = Set(try fileManager.contentsOfDirectory(atPath: url.path))
        let take = RecordedTake(files: TakeFiles(movieName: movieName, recordsScreen: recordsScreen, existing: existing))
        if take.files.isFolder {
            try fileManager.createDirectory(at: take.url, withIntermediateDirectories: false)
        }
        return take
    }
}

/// One take on disk: a movie, with a manifest beside it if it has markers, or
/// a folder with the camera's movie, the screen's, and `take.json`.
struct RecordedTake: Equatable, Sendable {

    let files: TakeFiles

    var name: String { files.name }

    /// What Finder shows: the movie or the folder.
    var url: URL {
        RecordingFolder.url.appending(path: files.name, directoryHint: files.isFolder ? .isDirectory : .notDirectory)
    }

    /// The movie with the person in it, which the voice clean-up works on.
    var camera: URL {
        RecordingFolder.url.appending(path: files.cameraPath, directoryHint: .notDirectory)
    }

    var screen: URL? {
        files.isFolder ? url.appending(path: TakeFiles.screen) : nil
    }

    private var manifest: URL {
        RecordingFolder.url.appending(path: files.manifestPath, directoryHint: .notDirectory)
    }

    var manifestName: String { manifest.lastPathComponent }

    /// What to select in Finder.
    var finderItems: [URL] {
        let hasSidecar = !files.isFolder && FileManager.default.fileExists(atPath: manifest.path)
        return hasSidecar ? [url, manifest] : [url]
    }

    /// Brings the take's manifest up to date, or removes one that the take does not keep.
    func write(_ manifest: TakeManifest) throws {
        if files.keeps(manifest) {
            try manifest.encoded().write(to: self.manifest, options: .atomic)
        } else if FileManager.default.fileExists(atPath: self.manifest.path) {
            try FileManager.default.removeItem(at: self.manifest)
        }
    }

    /// Removes what a take that recorded nothing left: its folder, or the
    /// manifest beside a movie that is not there. A folder with a movie in it stays.
    func discardIfEmpty() {
        let fileManager = FileManager.default
        if !files.isFolder, !fileManager.fileExists(atPath: camera.path) {
            try? fileManager.removeItem(at: manifest)
        }
        guard files.isFolder, let names = try? fileManager.contentsOfDirectory(atPath: url.path),
              Set(names).isSubset(of: [TakeFiles.manifest]) else { return }
        try? fileManager.removeItem(at: url)
    }
}
