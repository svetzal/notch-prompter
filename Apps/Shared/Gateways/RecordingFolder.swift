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

/// One take on disk: a movie, or a folder with the camera's movie, the screen's, and `take.json`.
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

    func write(_ manifest: TakeManifest) throws {
        try manifest.encoded().write(to: url.appending(path: TakeFiles.manifest), options: .atomic)
    }

    /// Removes the folder of a take that recorded nothing. A folder with a movie in it stays.
    func discardIfEmpty() {
        let fileManager = FileManager.default
        guard files.isFolder, let names = try? fileManager.contentsOfDirectory(atPath: url.path),
              Set(names).isSubset(of: [TakeFiles.manifest]) else { return }
        try? fileManager.removeItem(at: url)
    }
}
