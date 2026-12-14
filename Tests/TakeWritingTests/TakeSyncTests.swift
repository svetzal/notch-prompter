import AVFoundation
import Foundation
import NotchPrompterKit
import Synchronization
import Testing
@testable import TakeWriting

/// Drives the app's own movie writers with the samples of an imaginary take,
/// reads the finished files back, and measures how far apart the things that
/// happened together are.
@Suite("Take sync, measured in the finished files")
struct TakeSyncTests {

    /// One frame at 30 frames per second.
    private static let oneFrame = 1.0 / 30
    private static let systemAudio = "screen.mov system audio"

    @Test("both files stay in step when the microphone, the session, and the Mac's sound all run at different speeds")
    func driftingClocks() async throws {
        // Ten times what real clocks differ by, so a minute shows what a long take would.
        var take = SyntheticTake()
        take.sessionClockDrift = 0.0005
        take.microphoneDrift = 0.0003
        take.systemAudioDrift = -0.0004
        let (report, camera, screen) = try await record(take)

        // The system audio trails a speed difference by what it takes to follow
        // it: 0.12 % here, so about 5 ms. Real clocks give a tenth of that or less.
        try expectInStep(camera, screen, events: take.events.count, within: 0.001, systemAudioWithin: 0.006)
        #expect(camera.duration == screen.duration)
        #expect(report.failure == nil)
        #expect(report.camera?.droppedFrames == 0)
        #expect(report.camera?.microphoneGaps == GapTally())
    }

    /// Takes a few minutes, so it runs on request:
    /// `NOTCH_PROMPTER_LONG_TAKE=1 swift test --filter longTake`
    @Test(
        "a take of more than 30 minutes ends as much in step as it starts",
        .enabled(if: ProcessInfo.processInfo.environment["NOTCH_PROMPTER_LONG_TAKE"] != nil)
    )
    func longTake() async throws {
        var take = SyntheticTake()
        take.duration = 35 * 60
        take.eventInterval = 60
        take.sessionClockDrift = 50e-6
        take.microphoneDrift = 30e-6
        take.systemAudioDrift = -40e-6
        take.cameraSize = PixelSize(width: 160, height: 90)
        let (_, camera, screen) = try await record(take)

        try expectInStep(camera, screen, events: take.events.count, within: 0.001)
        #expect(camera.duration == screen.duration)
        for (name, offsets) in Self.offsets(camera, screen) {
            let first = try #require(offsets.first)
            let last = try #require(offsets.last)
            let widest = offsets.map(abs).max() ?? 0
            print("\(name): start \(first * 1_000) ms, end \(last * 1_000) ms, largest \(widest * 1_000) ms")
            #expect(abs(last - first) < 0.001)
        }
    }

    @Test("a microphone that keeps its own rate and channels is recorded at 48 kHz, in step")
    func otherMicrophoneFormat() async throws {
        var take = SyntheticTake()
        take.duration = 30
        take.microphoneRate = 44_100
        take.microphoneChannels = 2
        take.microphoneSilences = [8..<8.5]
        let (_, camera, screen) = try await record(take)

        try expectInStep(camera, screen, events: take.events.count, within: 0.002)
        #expect(camera.sounds.first?.sampleRate == 48_000)
        #expect(camera.duration == screen.duration)
    }

    @Test("silence fills every channel of audio that is not interleaved")
    func silenceWithoutInterleaving() throws {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)).formatDescription
        let silence = try AudioSamples.silence(frames: 100, format: format, at: .zero)
        #expect(AudioSamples.channels(of: silence) == [[Float]](repeating: [Float](repeating: 0, count: 100), count: 2))
    }

    @Test("a still screen has a picture from time zero to the end, as long as the camera's")
    func stillScreen() async throws {
        var take = SyntheticTake()
        take.duration = 15
        take.firstEvent = 100
        let (report, camera, screen) = try await record(take)

        #expect(screen.duration == camera.duration)
        #expect(screen.pictureTimes.first == 0)
        #expect(abs(screen.pictureDuration - screen.duration.seconds) < 0.001)
        let steps = zip(screen.pictureTimes.dropFirst(), screen.pictureTimes).map { $0 - $1 }
        #expect(steps.allSatisfy { $0 < 2.1 })
        #expect(abs((report.screen?.firstPictureAt ?? 0) - take.screenStart) < 0.05)
    }

    @Test("sound lost from the microphone and from the Mac becomes silence, and everything after it keeps its time")
    func lostSound() async throws {
        var take = SyntheticTake()
        take.duration = 40
        take.eventInterval = 8
        take.microphoneSilences = [7..<7.1, 15..<19]
        take.systemAudioSilences = [9..<9.05, 23..<27]
        let (report, camera, screen) = try await record(take)

        try expectInStep(camera, screen, events: take.events.count, within: 0.002)
        #expect(report.camera?.microphoneGaps.count == 2)
        #expect(abs((report.camera?.microphoneGaps.seconds ?? 0) - 4.1) < 0.1)
        // The Mac's sound also starts late, which is a gap too.
        #expect(report.screen?.systemAudioGaps.count == 3)
    }

    @Test("when the display's stream breaks, the camera's movie goes on to its end and the screen's is kept up to there")
    func screenFails() async throws {
        var take = SyntheticTake()
        take.duration = 20
        take.eventInterval = 4
        take.screenFailure = 10
        let (report, camera, screen) = try await record(take)

        #expect(report.failure == nil)
        #expect(report.screenProblem == "the test stopped it")
        #expect(abs(camera.duration.seconds - 20) < 0.1)
        #expect(camera.flashes.count == take.events.count)
        #expect(abs(screen.duration.seconds - 10) < 0.2)
        #expect(abs((report.screen?.duration ?? 0) - screen.duration.seconds) < 0.001)
        #expect(screen.flashes.count == 2)
    }

    @Test("a display that never gives a picture costs the take only its screen")
    func screenNeverStarts() async throws {
        var take = SyntheticTake()
        take.duration = 13
        take.screenStart = 100
        let folder = try TemporaryFolder()
        let report = try await take.record(into: folder.url)

        #expect(report.failure == nil)
        #expect(report.screen == nil)
        #expect(report.screenProblem != nil)
        #expect(abs(try await MovieReading(folder.camera).duration.seconds - 13) < 0.1)
    }

    @Test("without a microphone, the pictures of both files still line up")
    func noMicrophone() async throws {
        var take = SyntheticTake()
        take.duration = 20
        take.hasMicrophone = false
        take.sessionClockDrift = 0.0005
        let (_, camera, screen) = try await record(take)

        #expect(camera.sounds.isEmpty)
        #expect(screen.sounds.count == 1)
        #expect(camera.flashes.count == take.events.count)
        for (cameraFlash, screenFlash) in zip(camera.flashes, screen.flashes) {
            #expect(abs(cameraFlash - screenFlash) < 0.001)
        }
        #expect(camera.duration == screen.duration)
    }

    @Test("a take of the camera alone is one movie, cut to its format's shape while it records")
    func cameraAlone() async throws {
        var take = SyntheticTake()
        take.duration = 10
        take.recordsScreen = false
        take.format = .vertical
        take.cameraSize = PixelSize(width: 1_280, height: 720)
        let folder = try TemporaryFolder()
        let report = try await take.record(into: folder.url)
        let camera = try await MovieReading(folder.camera)

        #expect(camera.size == VideoCrop(source: take.cameraSize, format: .vertical).output)
        #expect(report.camera?.pixelSize == camera.size)
        #expect(camera.sounds.count == 1)
        #expect(abs((camera.sounds.first?.clicks.first ?? 0) - (camera.flashes.first ?? 1)) < 0.002)
        #expect(report.screen == nil && report.screenProblem == nil)
        #expect(!FileManager.default.fileExists(atPath: folder.screen.path))
    }

    @Test("a take says once that it has started, with the time of its time zero")
    func saysItStarted() async throws {
        var take = SyntheticTake()
        take.duration = 3
        take.recordsScreen = false
        let starts = Mutex<[Date]>([])
        take.onEvent = { event in
            if case .started(let start) = event { starts.withLock { $0.append(start) } }
        }
        let folder = try TemporaryFolder()
        let report = try await take.record(into: folder.url)

        #expect(starts.withLock { $0 } == [report.startedAt])
    }

    @Test(
        "a marker is at the moment it was made, in step with the picture, whatever the clocks do and however late it arrives",
        arguments: [(0, 0), (0.0005, 0.0003), (-0.0005, -0.0003)] as [(Double, Double)]
    )
    func markers(sessionClockDrift: Double, microphoneDrift: Double) async throws {
        var take = SyntheticTake()
        take.sessionClockDrift = sessionClockDrift
        take.microphoneDrift = microphoneDrift
        take.markers = take.events
        take.markerDelay = 0.3
        let (report, camera, screen) = try await record(take)

        #expect(report.markers.count == take.events.count)
        for (marker, flashes) in zip(report.markers, zip(camera.flashes, screen.flashes)) {
            #expect(abs(marker.time - flashes.0) < 0.001)
            #expect(abs(marker.time - flashes.1) < 0.001)
        }
    }

    @Test("a moment before time zero or after the end is not a marker, and each marker is reported as it is made")
    func markersOutsideTheTake() async throws {
        var take = SyntheticTake()
        take.duration = 10
        take.recordsScreen = false
        take.markers = [-2, 4, 6, 10.5]
        take.markerDelay = -1
        let counts = Mutex<[Int]>([])
        take.onEvent = { event in
            if case .markersChanged(let markers) = event { counts.withLock { $0.append(markers.count) } }
        }
        let folder = try TemporaryFolder()
        let report = try await take.record(into: folder.url)

        #expect(report.markers.map { $0.time.rounded() } == [4, 6])
        // The one after the end could only be told from the others once the take had ended.
        #expect(counts.withLock { $0 } == [1, 2, 3])
    }

    @Test("markers outlive a screen recording that fails")
    func markersWithoutScreen() async throws {
        var take = SyntheticTake()
        take.duration = 20
        take.screenFailure = 10
        take.markers = [5, 15]
        let (report, _, _) = try await record(take)

        #expect(report.screenProblem != nil)
        #expect(report.markers.map { $0.time.rounded() } == [5, 15])
    }

    @Test("a stop before the first frame ends the take without a movie, and never says that it started")
    func stoppedAtOnce() async throws {
        var take = SyntheticTake()
        take.duration = 0
        let hasStarted = Mutex(false)
        take.onEvent = { event in
            if case .started = event { hasStarted.withLock { $0 = true } }
        }
        let folder = try TemporaryFolder()
        let report = try await take.record(into: folder.url)

        #expect(!hasStarted.withLock { $0 })
        #expect(report.failure != nil)
        #expect(!FileManager.default.fileExists(atPath: folder.camera.path))
    }

    @Test("files cut off part way, as by a crash, still open and play up to the last fragment")
    func cutOff() async throws {
        let folder = try TemporaryFolder()
        let rescued = try TemporaryFolder()
        var take = SyntheticTake()
        take.duration = 45
        take.interruption = (40, {
            try? FileManager.default.copyItem(at: folder.camera, to: rescued.camera)
            try? FileManager.default.copyItem(at: folder.screen, to: rescued.screen)
        })
        _ = try await take.record(into: folder.url)

        for url in [rescued.camera, rescued.screen] {
            let movie = try await MovieReading(url)
            #expect(movie.duration.seconds >= 19)
            #expect(abs((movie.flashes.first ?? 0) - (movie.sounds.first?.clicks.first ?? 1)) < 0.002)
        }
    }

    @Test("a voice clean-up of camera.mov keeps it in step with screen.mov")
    func voiceCleanUp() async throws {
        let folder = try TemporaryFolder()
        var take = SyntheticTake()
        take.duration = 30
        _ = try await take.record(into: folder.url)
        // Apple's own equalizer, which is on every Mac.
        let equalizer = AudioUnitComponent(
            type: kAudioUnitType_Effect, subtype: kAudioUnitSubType_NBandEQ,
            manufacturer: kAudioUnitManufacturer_Apple, name: "AUNBandEQ", manufacturerName: "Apple"
        )
        let chain = [VoiceChain.Entry(id: UUID(), component: equalizer)]
        let result = try await TakeVoiceCleanUp.run(take: folder.camera, through: chain)

        #expect(result.original.lastPathComponent == "camera-original.mov")
        let camera = try await MovieReading(folder.camera)
        let screen = try await MovieReading(folder.screen)
        #expect(camera.duration == screen.duration)
        try expectInStep(camera, screen, events: take.events.count, within: 0.001)
    }

    @Test("the launch sweep puts an interrupted clean-up back, at the top and in a take's folder, and leaves other folders alone")
    func launchSweep() throws {
        let recordings = try TemporaryFolder()
        let files = FileManager.default
        for path in ["a-original.mov", "take/take.json", "take/camera-original.mov", "take/.camera-cleaning.mov",
                     "mine-original/camera-original.mov"] {
            let url = recordings.url.appending(path: path)
            try files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data().write(to: url)
        }

        #expect(TakeVoiceCleanUp.recoverInterrupted(in: recordings.url).count == 3)

        let left = try files.subpathsOfDirectory(atPath: recordings.url.path).filter { $0.contains(".") }
        #expect(Set(left) == ["a.mov", "take/take.json", "take/camera.mov", "mine-original/camera-original.mov"])
        #expect(TakeVoiceCleanUp.recoverInterrupted(in: recordings.url).isEmpty)
    }

    // MARK: - Measuring

    private func record(
        _ take: SyntheticTake
    ) async throws -> (TakeRecording.Report, camera: MovieReading, screen: MovieReading) {
        let folder = try TemporaryFolder()
        let report = try await take.record(into: folder.url)
        return (report, try await MovieReading(folder.camera), try await MovieReading(folder.screen))
    }

    /// How far each thing is from the camera's flash, event by event, in seconds.
    private static func offsets(_ camera: MovieReading, _ screen: MovieReading) -> [(String, [Double])] {
        let sounds = [("camera.mov microphone", camera.sounds[0]), ("screen.mov microphone", screen.sounds[0]),
                      (systemAudio, screen.sounds[1])]
        return ([("screen.mov picture", screen.flashes)] + sounds.map { ($0.0, $0.1.clicks) }).map { name, times in
            (name, zip(times, camera.flashes).map { $0 - $1 })
        }
    }

    private func expectInStep(
        _ camera: MovieReading, _ screen: MovieReading, events: Int, within limit: Double,
        systemAudioWithin systemAudioLimit: Double? = nil, sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        try #require(camera.sounds.count == 1 && screen.sounds.count == 2, sourceLocation: sourceLocation)
        #expect(max(limit, systemAudioLimit ?? 0) < Self.oneFrame, sourceLocation: sourceLocation)
        #expect(camera.flashes.count == events, sourceLocation: sourceLocation)
        for (name, offsets) in Self.offsets(camera, screen) {
            #expect(offsets.count == events, "\(name)", sourceLocation: sourceLocation)
            let widest = offsets.map(abs).max() ?? .infinity
            let allowed = name == Self.systemAudio ? systemAudioLimit ?? limit : limit
            #expect(widest < allowed, "\(name): \(offsets)", sourceLocation: sourceLocation)
        }
    }
}

/// A folder for a test's movies, removed when the test lets go of it.
private final class TemporaryFolder: Sendable {

    let url: URL
    var camera: URL { url.appending(path: TakeFiles.camera) }
    var screen: URL { url.appending(path: TakeFiles.screen) }

    init() throws {
        url = FileManager.default.temporaryDirectory
            .appending(path: "take-sync-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: url)
    }
}
