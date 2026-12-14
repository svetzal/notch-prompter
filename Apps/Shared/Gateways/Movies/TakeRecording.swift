import AVFoundation
import NotchPrompterKit

/// Writes one take: the camera's movie and, when asked, the screen's.
///
/// Every sample arrives on `queue`, and everything here runs there. That
/// confinement is what makes `@unchecked Sendable` honest. The Kit's
/// ``MicrophoneTimeline`` is the take's clock, and both movies start their
/// session at its time zero.
final class TakeRecording: @unchecked Sendable {

    struct MicrophoneSetup {
        /// The encoder settings.
        let settings: [String: Any]
        /// What its buffers are expected to hold. The first buffer has the last word.
        let format: CMAudioFormatDescription
    }

    /// What to write and how, decided before the take starts.
    struct Setup: @unchecked Sendable {
        let cameraURL: URL
        /// `nil` for a take of the camera alone.
        let screenURL: URL?
        let format: VideoFormat
        /// The encoder settings for the camera, without a size.
        let videoSettings: [String: Any]
        /// `nil` for a take without sound.
        let microphone: MicrophoneSetup?
        /// The clock that camera and microphone samples are timed on.
        let clock: any CMSyncProtocol
    }

    /// Something a take reports while it records, or at its end.
    enum Event: Sendable {
        /// The camera's first picture is in its movie. Gives the wall-clock
        /// time of time zero. Comes at most once.
        case started(Date)
        /// A marker was added. Gives all of them.
        case markersChanged([TakeManifest.Marker])
        /// The screen's recording stopped. The camera's goes on.
        case screenStopped(String)
        /// The take is over and its files are closed. Comes once, and last.
        case ended(Report)
    }

    /// How a take ended.
    struct Report: Sendable {
        /// `nil` when the camera's movie is complete and playable.
        var failure: String?
        /// Why the take ended on its own, if it did.
        var note: String?
        /// The wall-clock time of time zero.
        var startedAt = Date.distantPast
        var duration = 0.0
        var camera: TakeManifest.Camera?
        var screen: TakeManifest.Screen?
        var screenProblem: String?
        var markers: [TakeManifest.Marker] = []
    }

    /// How long to wait for a first camera frame, in seconds of sound.
    private static let cameraPatience = 10.0

    let queue: DispatchQueue
    private let setup: Setup
    private let now: @Sendable () -> Date
    /// Runs on `queue`.
    private let onEvent: @Sendable (Event) -> Void

    private var report = Report()
    private var hasEnded = false
    private var start: TakeStart
    private var earlySound: [CMSampleBuffer] = []
    private var timeline: MicrophoneTimeline?
    private var markers = TakeMarkers()
    private var microphoneFormat: CMAudioFormatDescription?
    private var camera: MovieWriter?
    private var screen: ScreenMovie?
    /// Holds the take's end until the screen's movie has closed.
    private let screenClosing = DispatchGroup()
    private var cameraSize = PixelSize(width: 0, height: 0)
    private var droppedFrames = 0
    private var lastFrameTime = -1.0
    private var frameInterval = 0.0

    init(
        setup: Setup,
        queue: DispatchQueue,
        now: @escaping @Sendable () -> Date = { .now },
        onEvent: @escaping @Sendable (Event) -> Void
    ) {
        self.setup = setup
        self.queue = queue
        self.now = now
        self.onEvent = onEvent
        start = TakeStart(expectsMicrophone: setup.microphone != nil)
        microphoneFormat = setup.microphone?.format
    }

    /// Whether the movies can take another picture now. A camera cannot wait
    /// for this, so only a source that is not live asks.
    var isReadyForPictures: Bool {
        camera?.isReadyForVideo != false && screen?.isReadyForPictures != false
    }

    // MARK: - Samples in

    func add(cameraFrame sample: CMSampleBuffer) {
        guard !hasEnded else { return }
        let time = sample.presentationTimeStamp.seconds
        if timeline == nil {
            guard let origin = start.frameArrived(at: time) else { return }
            do {
                try open(at: origin, firstFrame: sample)
            } catch {
                return end(failure: error.localizedDescription)
            }
        }
        guard let takeTime = timeline?.takeTime(at: time) else { return }
        // Following the microphone's clock must never turn time back.
        let placed = CMTime(takeSeconds: takeTime)
        if placed > CMTime(takeSeconds: lastFrameTime), let frame = try? sample.retimed(at: placed),
           camera?.appendVideo(frame) == true {
            if lastFrameTime < 0 {
                onEvent(.started(report.startedAt))
            } else {
                frameInterval = takeTime - lastFrameTime
            }
            lastFrameTime = takeTime
        } else {
            droppedFrames += 1
        }
        advance(to: takeTime)
    }

    func cameraFrameWasDropped() {
        if timeline != nil, !hasEnded { droppedFrames += 1 }
    }

    func add(microphone sample: CMSampleBuffer) {
        guard !hasEnded, setup.microphone != nil, sample.numSamples > 0 else { return }
        let time = sample.presentationTimeStamp.seconds
        guard timeline != nil else {
            start.soundArrived(at: time)
            earlySound.append(sample)
            if let first = earlySound.first, time - first.presentationTimeStamp.seconds > Self.cameraPatience {
                end(failure: "no picture came from the camera")
            }
            return
        }
        write(microphone: sample)
        if let takeTime = timeline?.takeTime(at: time) {
            advance(to: takeTime)
        }
    }

    /// A picture of the display, timed on `clock`.
    func add(screenPicture sample: CMSampleBuffer, on clock: any CMSyncProtocol) {
        guard !hasEnded, let takeTime = takeTime(of: sample.presentationTimeStamp, on: clock) else { return }
        screen?.add(picture: sample, takenAt: takeTime)
        stopScreenIfFailed()
    }

    /// The Mac's own sound, timed on `clock`.
    func add(systemAudio sample: CMSampleBuffer, on clock: any CMSyncProtocol) {
        guard !hasEnded, let takeTime = takeTime(of: sample.presentationTimeStamp, on: clock) else { return }
        screen?.add(systemAudio: sample, at: takeTime)
        stopScreenIfFailed()
    }

    /// The person marked a moment, timed on `clock`. The time is the moment
    /// itself, so it does not matter how long this took to arrive.
    func addMarker(at moment: CMTime, on clock: any CMSyncProtocol) {
        guard !hasEnded, let takeTime = takeTime(of: moment, on: clock), markers.add(at: takeTime) else { return }
        onEvent(.markersChanged(markers.all))
    }

    /// The display's stream could not start, or stopped.
    func screenStreamFailed(_ reason: String) {
        guard !hasEnded else { return }
        guard let screen else {
            // Not started yet. The take starts without its screen.
            if setup.screenURL != nil, timeline == nil { noteScreenProblem(reason) }
            return
        }
        screen.fail(reason)
        stopScreenIfFailed()
    }

    // MARK: - Starting

    private func open(at origin: Double, firstFrame: CMSampleBuffer) throws {
        guard let dimensions = firstFrame.formatDescription?.dimensions else {
            throw MovieWriter.WriterError.refused("this camera's pictures")
        }
        // A buffer says what the microphone really gives.
        microphoneFormat = earlySound.first?.formatDescription ?? microphoneFormat
        let track = try setup.microphone.map { try Self.track(for: $0, giving: microphoneFormat) }
        let crop = VideoCrop(
            source: PixelSize(width: Int(dimensions.width), height: Int(dimensions.height)), format: setup.format
        )
        cameraSize = crop.encodedSize
        camera = try MovieWriter(
            url: setup.cameraURL,
            videoSettings: Self.sized(setup.videoSettings, for: crop),
            audioTracks: track.map { [$0] } ?? []
        )
        if let screenURL = setup.screenURL, report.screenProblem == nil {
            screen = try ScreenMovie(url: screenURL, microphone: track)
        }
        report.startedAt = now().addingTimeInterval(origin - setup.clock.time.seconds)
        let sampleRate = microphoneFormat?.audioStreamBasicDescription?.mSampleRate ?? Double(MovieWriter.timeScale)
        timeline = MicrophoneTimeline(sampleRate: sampleRate, origin: origin)
        for sample in earlySound {
            write(microphone: sample)
        }
        earlySound = []
    }

    private static func track(
        for microphone: MicrophoneSetup, giving format: CMAudioFormatDescription?
    ) throws -> MovieWriter.AudioTrack {
        var settings = microphone.settings
        if let channels = format?.audioStreamBasicDescription?.mChannelsPerFrame {
            settings[AVNumberOfChannelsKey] = min(2, Int(channels))
        }
        return MovieWriter.AudioTrack(name: "Microphone", settings: settings)
    }

    /// The encoder settings with the movie's size. For a cut, aspect fill
    /// scales the frame to cover that size and cuts the rest equally from both sides.
    private static func sized(_ settings: [String: Any], for crop: VideoCrop) -> [String: Any] {
        var settings = settings
        settings[AVVideoWidthKey] = crop.encodedSize.width
        settings[AVVideoHeightKey] = crop.encodedSize.height
        settings[AVVideoScalingModeKey] = crop.needsCrop ? AVVideoScalingModeResizeAspectFill : nil
        return settings
    }

    // MARK: - Writing

    private func takeTime(of moment: CMTime, on clock: any CMSyncProtocol) -> Double? {
        timeline?.takeTime(at: clock.convertTime(moment, to: setup.clock).seconds)
    }

    private func write(microphone sample: CMSampleBuffer) {
        guard let timeline, let format = sample.formatDescription,
              format.audioStreamBasicDescription?.mSampleRate == timeline.sampleRate else { return }
        let frames = sample.numSamples
        guard let placement = self.timeline?.place(bufferAt: sample.presentationTimeStamp.seconds, frames: frames) else { return }
        writeSilence(placement.silence, endingAt: timeline.position + placement.silence)
        guard placement.dropped < frames else { return }
        let start = audioTime(timeline.position + placement.silence)
        if let kept = try? AudioSamples.trimmed(sample, dropping: placement.dropped, at: start) {
            appendToBoth(kept)
        }
    }

    private func writeSilence(_ frames: Int, endingAt end: Int) {
        guard frames > 0, let microphoneFormat,
              let silence = try? AudioSamples.silence(
                frames: frames, format: microphoneFormat, at: audioTime(end - frames)
              ) else { return }
        appendToBoth(silence)
    }

    private func appendToBoth(_ sound: CMSampleBuffer) {
        camera?.appendAudio(sound, toTrack: 0)
        screen?.add(microphone: sound)
    }

    private func audioTime(_ frame: Int) -> CMTime {
        CMTime(value: CMTimeValue(frame), timescale: CMTimeScale(timeline?.sampleRate ?? Double(MovieWriter.timeScale)))
    }

    /// Fills in whatever has fallen behind `now`, and notices a movie that failed.
    private func advance(to now: Double) {
        if setup.microphone != nil, let timeline,
           let target = TakeTimeline.fillTarget(position: Double(timeline.position) / timeline.sampleRate, now: now) {
            fillMicrophone(toFrame: Int(target * timeline.sampleRate))
        }
        screen?.advance(to: now)
        stopScreenIfFailed()
        if let failure = camera?.failure {
            end(failure: failure)
        }
    }

    private func fillMicrophone(toFrame frame: Int, isEnd: Bool = false) {
        guard let silence = timeline?.fill(toFrame: frame, isEnd: isEnd), let position = timeline?.position else { return }
        writeSilence(silence, endingAt: position)
    }

    // MARK: - Ending

    /// Ends the take and closes its files. Safe to call more than once.
    /// `note` says why, when nobody asked for the end.
    func end(note: String? = nil) {
        guard !hasEnded else { return }
        guard let timeline, let camera else {
            return end(failure: note ?? "it stopped before the camera gave a picture")
        }
        hasEnded = true
        let endFrame = TakeTimeline.endFrame(
            microphoneFrames: setup.microphone == nil ? 0 : timeline.position,
            pictureEnds: [lastFrameTime + frameInterval, screen?.lastPictureTime ?? 0],
            sampleRate: timeline.sampleRate
        )
        if setup.microphone != nil {
            fillMicrophone(toFrame: endFrame, isEnd: true)
        }
        let duration = Double(endFrame) / timeline.sampleRate
        report.note = note
        report.duration = duration
        report.markers = markers.within(duration: duration)
        report.camera = TakeManifest.Camera(
            file: setup.cameraURL.lastPathComponent,
            pixelSize: cameraSize,
            audioTracks: setup.microphone == nil ? [] : [.microphone],
            droppedFrames: droppedFrames,
            microphoneGaps: self.timeline?.gaps ?? GapTally()
        )
        closeScreen(at: duration)
        camera.finish(at: CMTime(takeSeconds: duration), on: queue) { [self] failure in
            if let failure {
                report.failure = failure
                report.camera = nil
            }
            finishReport()
        }
    }

    private func end(failure: String) {
        guard !hasEnded else { return }
        hasEnded = true
        report.failure = failure
        report.markers = markers.all
        if let timeline {
            closeScreen(at: Double(timeline.position) / timeline.sampleRate)
        }
        finishReport()
    }

    private func finishReport() {
        screenClosing.notify(queue: queue) { [self] in
            onEvent(.ended(report))
        }
    }

    private func stopScreenIfFailed() {
        guard let problem = screen?.problem, let timeline else { return }
        closeScreen(at: max(Double(timeline.position) / timeline.sampleRate, screen?.lastPictureTime ?? 0))
        noteScreenProblem(problem)
    }

    private func noteScreenProblem(_ problem: String) {
        report.screenProblem = problem
        onEvent(.screenStopped(problem))
    }

    /// Closes the screen's movie `seconds` into the take. What it holds up to then is kept.
    private func closeScreen(at seconds: Double) {
        guard let screen else { return }
        self.screen = nil
        screenClosing.enter()
        screen.finish(at: seconds, on: queue) { [self] manifest in
            report.screen = manifest
            report.screenProblem = report.screenProblem ?? screen.problem
            screenClosing.leave()
        }
    }
}
