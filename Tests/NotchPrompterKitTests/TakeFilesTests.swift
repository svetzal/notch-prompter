import Foundation
import Testing
@testable import NotchPrompterKit

@Suite("Take files")
struct TakeFilesTests {

    private static let movie = "2026-12-13-101500-launch.mov"

    @Test("a take of the camera alone is one movie, as it always was")
    func cameraAlone() {
        let files = TakeFiles(movieName: Self.movie, recordsScreen: false, existing: [Self.movie])
        #expect(!files.isFolder)
        #expect(files.name == "2026-12-13-101500-launch-2.mov")
        #expect(files.cameraPath == files.name)
    }

    @Test("a take with the screen is a folder with the take's name, without the extension")
    func folder() {
        let files = TakeFiles(movieName: Self.movie, recordsScreen: true, existing: [Self.movie])
        #expect(files.isFolder)
        #expect(files.name == "2026-12-13-101500-launch")
        #expect(files.cameraPath == "2026-12-13-101500-launch/camera.mov")
        let second = TakeFiles(movieName: Self.movie, recordsScreen: true, existing: [files.name])
        #expect(second.name == "2026-12-13-101500-launch-2")
    }

    @Test("a movie's manifest is beside it and is not a movie; a folder's is inside it")
    func manifestPath() {
        let movie = TakeFiles(movieName: Self.movie, recordsScreen: false, existing: [])
        #expect(movie.manifestPath == "2026-12-13-101500-launch.take.json")
        let folder = TakeFiles(movieName: Self.movie, recordsScreen: true, existing: [])
        #expect(folder.manifestPath == "2026-12-13-101500-launch/take.json")
    }

    @Test("a take of the camera alone has a manifest only when it has markers; a folder always has one")
    func keepsManifest() {
        var manifest = TakeManifest(startedAt: .distantPast, script: nil, display: nil)
        let movie = TakeFiles(movieName: Self.movie, recordsScreen: false, existing: [])
        let folder = TakeFiles(movieName: Self.movie, recordsScreen: true, existing: [])
        #expect(!movie.keeps(manifest))
        #expect(folder.keeps(manifest))
        manifest.markers = [.init(time: 1)]
        #expect(movie.keeps(manifest))
    }

    @Test("a new take never gets a name whose manifest is already there, even with its movie gone")
    func heldByManifest() {
        let existing: Set = ["2026-12-13-101500-launch.take.json"]
        let files = TakeFiles(movieName: Self.movie, recordsScreen: false, existing: existing)
        #expect(files.name == "2026-12-13-101500-launch-2.mov")
    }

    @Test("the voice clean-up and its launch sweep leave a movie's manifest alone")
    func sweepIgnoresManifests() {
        let names: Set = ["a-original.mov", "a.take.json", "b.mov", "b-original.mov", "b.take.json"]
        #expect(VoiceCleanUpFiles.interruptedCleanUps(in: names) == [
            .restoreOriginal(original: "a-original.mov", take: "a.mov")
        ])
        #expect(VoiceCleanUpFiles(takeName: "b.mov", existing: ["b.mov", "b.take.json"]).keepsTakeAsOriginal)
    }

    @Test("an interrupted clean-up inside a take's folder puts camera.mov back")
    func sweepsTakeFolders() {
        let names: Set = ["take.json", "screen.mov", "camera-original.mov", ".camera-cleaning.mov"]
        #expect(TakeFiles.interruptedCleanUps(inFolderHolding: names) == [
            .removeWorkingFile(".camera-cleaning.mov"),
            .restoreOriginal(original: "camera-original.mov", take: "camera.mov")
        ])
    }

    @Test("files the app did not make are left alone, in a take's folder and in any other")
    func leavesOtherFilesAlone() {
        #expect(TakeFiles.interruptedCleanUps(inFolderHolding: ["camera-original.mov"]).isEmpty)
        #expect(TakeFiles.interruptedCleanUps(inFolderHolding: ["take.json", "camera.mov", "edit-original.mov"]).isEmpty)
    }
}

@Suite("Take manifest")
struct TakeManifestTests {

    private var manifest: TakeManifest {
        var manifest = TakeManifest(
            startedAt: Date(timeIntervalSince1970: 1_797_174_900.25),
            script: .init(title: "Launch", file: "Launch.md"),
            display: .init(name: "Studio Display", scale: 2)
        )
        manifest.duration = 12.5
        manifest.camera = .init(
            pixelSize: PixelSize(width: 1_920, height: 1_080), audioTracks: [.microphone],
            droppedFrames: 1, microphoneGaps: GapTally()
        )
        manifest.screen = .init(
            pixelSize: PixelSize(width: 5_120, height: 2_880), audioTracks: [.microphone, .systemAudio], duration: 12.5,
            droppedFrames: 0, lateFrames: 2, firstPictureAt: 0.25, systemAudioGaps: GapTally(count: 1, seconds: 0.5)
        )
        return manifest
    }

    /// Other tools read this file. A change here must only add to it.
    @Test("take.json names the files, the start, the length, the sizes, the display, the script, and what was lost")
    func format() throws {
        #expect(String(data: try manifest.encoded(), encoding: .utf8) == """
            {
              "camera" : {
                "audioTracks" : [
                  "microphone"
                ],
                "droppedFrames" : 1,
                "file" : "camera.mov",
                "microphoneGaps" : {
                  "count" : 0,
                  "seconds" : 0
                },
                "pixelSize" : {
                  "height" : 1080,
                  "width" : 1920
                }
              },
              "display" : {
                "name" : "Studio Display",
                "scale" : 2
              },
              "duration" : 12.5,
              "screen" : {
                "audioTracks" : [
                  "microphone",
                  "systemAudio"
                ],
                "droppedFrames" : 0,
                "duration" : 12.5,
                "file" : "screen.mov",
                "firstPictureAt" : 0.25,
                "lateFrames" : 2,
                "pixelSize" : {
                  "height" : 2880,
                  "width" : 5120
                },
                "systemAudioGaps" : {
                  "count" : 1,
                  "seconds" : 0.5
                }
              },
              "script" : {
                "file" : "Launch.md",
                "title" : "Launch"
              },
              "startedAt" : "2026-12-13T15:15:00.250Z",
              "version" : 1
            }
            """)
    }

    @Test("what is written reads back the same, with and without markers")
    func roundTrip() throws {
        #expect(try TakeManifest(decoding: manifest.encoded()) == manifest)
        var marked = manifest
        marked.markers = [.init(time: 1.5), .init(time: 8)]
        #expect(try TakeManifest(decoding: marked.encoded()) == marked)
    }

    /// Markers only add to the format, so the version stays.
    @Test("a take of the camera alone names its movie and its markers, and has no display")
    func cameraAlone() throws {
        var manifest = TakeManifest(startedAt: Date(timeIntervalSince1970: 0), script: nil, display: nil)
        manifest.duration = 9
        manifest.camera = .init(
            file: "launch.mov", pixelSize: PixelSize(width: 2, height: 2), audioTracks: [],
            droppedFrames: 0, microphoneGaps: GapTally()
        )
        manifest.markers = [.init(time: 3.25)]
        #expect(String(data: try manifest.encoded(), encoding: .utf8) == """
            {
              "camera" : {
                "audioTracks" : [

                ],
                "droppedFrames" : 0,
                "file" : "launch.mov",
                "microphoneGaps" : {
                  "count" : 0,
                  "seconds" : 0
                },
                "pixelSize" : {
                  "height" : 2,
                  "width" : 2
                }
              },
              "duration" : 9,
              "markers" : [
                {
                  "time" : 3.25
                }
              ],
              "startedAt" : "1970-01-01T00:00:00.000Z",
              "version" : 1
            }
            """)
    }

    @Test("a take cut off by a crash has a manifest without a duration")
    func unfinished() throws {
        let started = TakeManifest(
            startedAt: Date(timeIntervalSince1970: 0), script: nil, display: .init(name: "Built-in", scale: 2)
        )
        let read = try TakeManifest(decoding: started.encoded())
        #expect(read.duration == nil && read.camera == nil && read.script == nil)
    }
}

@Suite("Screen source")
struct ScreenSourceTests {

    private let studio = DisplayChoice(id: "A", name: "Studio Display")

    @Test("Off needs nothing, not even access")
    func off() {
        let source = ScreenSource(choice: nil, connected: ["A"], hasAccess: false)
        #expect(source == .off)
        #expect(source.allowsRecording)
        #expect(source.notice == nil)
    }

    @Test("a connected display with access is ready")
    func ready() {
        let source = ScreenSource(choice: studio, connected: ["B", "A"], hasAccess: true)
        #expect(source == .ready("A"))
        #expect(source.allowsRecording)
        #expect(source.notice == nil)
    }

    @Test("without access a take cannot start, and the notice leads to System Settings")
    func needsAccess() {
        let source = ScreenSource(choice: studio, connected: ["A"], hasAccess: false)
        #expect(!source.allowsRecording)
        #expect(source.notice?.canOpenSettings == true)
        #expect(source.notice?.medium == .screen)
    }

    @Test("a display that went away is named, never swapped for another one")
    func notConnected() {
        let source = ScreenSource(choice: studio, connected: ["B"], hasAccess: true)
        #expect(source == .notConnected("Studio Display"))
        #expect(!source.allowsRecording)
        #expect(source.notice?.title.contains("Studio Display") == true)
        #expect(source.notice?.canOpenSettings == false)
    }
}
