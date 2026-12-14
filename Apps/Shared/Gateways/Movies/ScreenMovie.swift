import AVFoundation
import NotchPrompterKit

/// The screen's side of a take: `screen.mov`, with a copy of the microphone
/// and the system audio as separate tracks.
///
/// Used only on the queue of the ``TakeRecording`` that owns it, which is
/// what makes `@unchecked Sendable` honest. Nothing here can stop the
/// camera: a failure sets ``problem`` and the take goes on.
final class ScreenMovie: @unchecked Sendable {

    private static let systemAudioChannels = 2

    /// The rate the screen's stream is asked for.
    static let sampleRate = 48_000.0

    /// Why the screen recording cannot go on.
    private(set) var problem: String?

    private let url: URL
    private let microphone: MovieWriter.AudioTrack?
    private let systemAudioFormat: CMAudioFormatDescription
    private var writer: MovieWriter?
    private var pictures = ScreenPictureTimeline()
    private var systemAudio = SystemAudioAligner(channelCount: systemAudioChannels, sampleRate: sampleRate)
    /// Sound from before the first picture, which opens the movie.
    private var earlySound: [(sample: CMSampleBuffer, track: Int)] = []
    private var latestPicture: CMSampleBuffer?
    /// When ``latestPicture`` was taken, until it is written.
    private var waitingPictureTime: Double?
    private var droppedFrames = 0
    private var pixelSize = PixelSize(width: 0, height: 0)

    init(url: URL, microphone: MovieWriter.AudioTrack?) throws {
        self.url = url
        self.microphone = microphone
        systemAudioFormat = try AudioSamples.format(sampleRate: Self.sampleRate, channels: Self.systemAudioChannels)
    }

    /// When the last picture written shows, in seconds into the take.
    var lastPictureTime: Double {
        pictures.lastWritten ?? 0
    }

    var isReadyForPictures: Bool {
        writer?.isReadyForVideo != false
    }

    /// Records a reason to stop, unless there is one already.
    func fail(_ reason: String) {
        problem = problem ?? reason
    }

    // MARK: - Media, at times in seconds into the take

    func add(microphone sample: CMSampleBuffer) {
        addSound(sample, track: 0)
    }

    func add(picture sample: CMSampleBuffer, takenAt time: Double) {
        guard problem == nil else { return }
        if waitingPictureTime != nil { droppedFrames += 1 }
        latestPicture = sample
        waitingPictureTime = time
        do {
            try openIfNeeded(for: sample)
            try writeWaitingPicture()
        } catch {
            fail(error.localizedDescription)
        }
    }

    func add(systemAudio sample: CMSampleBuffer, at time: Double) {
        guard problem == nil, let channels = AudioSamples.channels(of: sample) else { return }
        addSystemAudio(systemAudio.append(channels, at: time))
    }

    /// Writes what is due by `now`: a picture the writer was not ready for,
    /// a still screen's picture again, and silence for missing system audio.
    func advance(to now: Double) {
        guard problem == nil else { return }
        do {
            try writeWaitingPicture()
            if waitingPictureTime == nil, writer?.isReadyForVideo == true, let latestPicture,
               let time = pictures.repeatTime(now: now) {
                try write(latestPicture, at: time)
            }
        } catch {
            return fail(error.localizedDescription)
        }
        if let target = TakeTimeline.fillTarget(position: Double(systemAudio.position) / Self.sampleRate, now: now) {
            addSystemAudio(systemAudio.fill(toFrame: Int(target * Self.sampleRate)))
        }
        if pictures.isOverdue(now: now) {
            fail("no picture came from the display")
        } else if let failure = writer?.failure {
            fail(failure)
        }
    }

    /// Closes the movie `seconds` into the take. `completion` gets what the
    /// manifest says about it, or `nil` with ``problem`` set when there is no movie.
    func finish(at seconds: Double, on queue: DispatchQueue, completion: @escaping @Sendable (TakeManifest.Screen?) -> Void) {
        // The writer may have been busy with the last picture until now.
        try? writeWaitingPicture()
        addSystemAudio(systemAudio.fill(toFrame: Int((seconds * Self.sampleRate).rounded()), isEnd: true))
        guard let writer else {
            fail("the recording ended before the display gave a picture")
            return completion(nil)
        }
        let screen = TakeManifest.Screen(
            pixelSize: pixelSize,
            audioTracks: (microphone == nil ? [] : [.microphone]) + [.systemAudio],
            duration: seconds,
            droppedFrames: droppedFrames,
            lateFrames: pictures.lateCount,
            firstPictureAt: pictures.firstPictureAt ?? 0,
            systemAudioGaps: systemAudio.gaps
        )
        let closingPicture = pictures.closingTime(end: seconds).flatMap { time in
            try? latestPicture?.retimed(at: CMTime(takeSeconds: time), duration: CMTime(takeSeconds: seconds - time))
        }
        writer.finish(at: CMTime(takeSeconds: seconds), closingPicture: closingPicture, on: queue) { [self] failure in
            if let failure { fail(failure) }
            completion(failure == nil ? screen : nil)
        }
    }

    // MARK: - Writing

    private func openIfNeeded(for picture: CMSampleBuffer) throws {
        guard writer == nil, let dimensions = picture.formatDescription?.dimensions else { return }
        pixelSize = PixelSize(width: Int(dimensions.width), height: Int(dimensions.height))
        let systemTrack = MovieWriter.AudioTrack(name: "System Audio", settings: Self.systemAudioSettings)
        let writer = try MovieWriter(
            url: url,
            videoSettings: Self.videoSettings(size: pixelSize),
            audioTracks: (microphone.map { [$0] } ?? []) + [systemTrack]
        )
        for (sample, track) in earlySound {
            writer.appendAudio(sample, toTrack: track)
        }
        earlySound = []
        self.writer = writer
    }

    private func writeWaitingPicture() throws {
        guard let time = waitingPictureTime, let latestPicture, writer?.isReadyForVideo == true else { return }
        waitingPictureTime = nil
        try write(latestPicture, at: pictures.write(pictureTakenAt: time))
    }

    private func write(_ picture: CMSampleBuffer, at time: Double) throws {
        if try writer?.appendVideo(picture.retimed(at: CMTime(takeSeconds: time))) != true {
            droppedFrames += 1
        }
    }

    private func addSystemAudio(_ channels: [[Float]]) {
        guard let frames = channels.first?.count, frames > 0 else { return }
        do {
            let start = systemAudio.position - frames
            addSound(
                try AudioSamples.interleaved(
                    channels, format: systemAudioFormat,
                    at: CMTime(value: CMTimeValue(start), timescale: CMTimeScale(Self.sampleRate))
                ),
                track: microphone == nil ? 0 : 1
            )
        } catch {
            fail(error.localizedDescription)
        }
    }

    private func addSound(_ sample: CMSampleBuffer, track: Int) {
        guard problem == nil else { return }
        if let writer {
            writer.appendAudio(sample, toTrack: track)
        } else {
            earlySound.append((sample, track))
        }
    }

    private static var systemAudioSettings: [String: Any] {
        [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: systemAudioChannels,
            AVEncoderBitRateKey: 192_000
        ]
    }

    /// HEVC at the display's own size, tagged with the colours the stream is asked for.
    private static func videoSettings(size: PixelSize) -> [String: Any] {
        [
            AVVideoCodecKey: AVVideoCodecType.hevc.rawValue,
            AVVideoWidthKey: size.width,
            AVVideoHeightKey: size.height,
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2
            ]
        ]
    }
}

extension CMTime {

    /// A moment in a take, on the movies' own time scale.
    init(takeSeconds seconds: Double) {
        self.init(value: CMTimeValue((seconds * Double(MovieWriter.timeScale)).rounded()), timescale: MovieWriter.timeScale)
    }
}
