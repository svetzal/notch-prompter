import AVFoundation
import NotchPrompterKit
@testable import TakeWriting

/// Feeds a ``TakeRecording`` the samples of an imaginary take, as the camera,
/// the microphone, and the screen would give them, at any speed.
///
/// Nothing reads the real clock: every time below is a number of seconds on
/// the imaginary Mac's host clock, after ``epoch``. At each event the
/// camera sees a flash, the microphone and the system play a click, and the
/// screen turns white for a moment. Between events the screen is still, so
/// it gives no pictures at all.
struct SyntheticTake: Sendable {

    var duration = 60.0
    var eventInterval = 10.0
    var firstEvent = 5.0
    /// How fast the capture session's clock runs, against the host clock.
    var sessionClockDrift = 0.0
    /// How fast the microphone makes samples, against the session's clock.
    var microphoneDrift = 0.0
    /// How fast the system audio makes samples, against the host clock.
    var systemAudioDrift = 0.0
    var hasMicrophone = true
    /// The rate and channels of the microphone's buffers, whatever the app asked for.
    var microphoneRate = 48_000.0
    var microphoneChannels = 1
    var recordsScreen = true
    /// When the display's stream gives its first picture and sound.
    var screenStart = 0.4
    /// Spans in which a source gives nothing, though its clock goes on.
    var microphoneSilences: [Range<Double>] = []
    var systemAudioSilences: [Range<Double>] = []
    /// When the display's stream breaks.
    var screenFailure: Double?
    var cameraSize = PixelSize(width: 320, height: 180)
    var format = VideoFormat.horizontal
    /// Run on the take's queue when the feed has reached `time`.
    var interruption: (time: Double, action: @Sendable () -> Void)?
    /// When the person marks a moment.
    var markers: [Double] = []
    /// How long a marker takes to reach the take.
    var markerDelay = 0.0
    /// Run for everything the take reports.
    var onEvent: @Sendable (TakeRecording.Event) -> Void = { _ in }

    static let epoch = 5_000.0
    static let frameRate = 30.0
    static let flashLength = 0.2
    private static let sampleRate = 48_000.0
    private static let bufferFrames = 1_024

    var events: [Double] {
        Array(stride(from: firstEvent, to: duration - 1, by: eventInterval))
    }

    /// Records the take into `folder`.
    func record(into folder: URL) async throws -> TakeRecording.Report {
        let host = CMClockGetHostTimeClock()
        // A clock that runs a little fast, so the app's own conversion between clocks is what is tested.
        let session = try CMTimebase(sourceClock: host)
        let anchor = CMTime(seconds: Self.epoch, preferredTimescale: 1_000_000_000)
        try session.setRateAndAnchorTime(rate: 1 + sessionClockDrift, anchorTime: anchor, referenceTime: anchor)

        let microphoneFormat = try AudioSamples.format(sampleRate: microphoneRate, channels: microphoneChannels)
        let setup = TakeRecording.Setup(
            cameraURL: folder.appending(path: TakeFiles.camera),
            screenURL: recordsScreen ? folder.appending(path: TakeFiles.screen) : nil,
            format: format,
            videoSettings: [AVVideoCodecKey: AVVideoCodecType.h264.rawValue],
            microphone: hasMicrophone ? .init(
                settings: [
                    AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: Self.sampleRate,
                    AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 64_000
                ],
                // What the app asked for. The buffers have the last word.
                format: try AudioSamples.format(sampleRate: Self.sampleRate, channels: 1)
            ) : nil,
            clock: session
        )
        let (reports, continuation) = AsyncStream<TakeRecording.Report>.makeStream()
        let recording = TakeRecording(
            setup: setup,
            queue: DispatchQueue(label: "synthetic-take"),
            now: { Date(timeIntervalSince1970: 0) },
            onEvent: { [onEvent] event in
                onEvent(event)
                if case .ended(let report) = event { continuation.yield(report) }
            }
        )
        let feed = try Feed(take: self, host: host, microphoneFormat: microphoneFormat)
        try await feed.run(into: recording)
        for await report in reports { return report }
        throw CancellationError()
    }

    /// Makes each source's samples in the order they would arrive.
    private final class Feed: @unchecked Sendable {

        private let take: SyntheticTake
        private let host: CMClock
        private let microphoneFormat: CMAudioFormatDescription
        private let systemFormat: CMAudioFormatDescription
        private let camera: (dark: CVPixelBuffer, light: CVPixelBuffer)
        private let screen: (dark: CVPixelBuffer, light: CVPixelBuffer)
        private var frame = 0
        private var microphoneBuffer = 0
        private var systemBuffer = 0
        private var screenChanges: [(time: Double, isLight: Bool)]
        private var markers: [Double]

        init(take: SyntheticTake, host: CMClock, microphoneFormat: CMAudioFormatDescription) throws {
            self.take = take
            self.host = host
            self.microphoneFormat = microphoneFormat
            systemFormat = try AudioSamples.format(sampleRate: sampleRate, channels: 2)
            camera = (try pixels(luma: 16, size: take.cameraSize), try pixels(luma: 235, size: take.cameraSize))
            let display = PixelSize(width: 640, height: 400)
            screen = (try pixels(luma: 16, size: display), try pixels(luma: 235, size: display))
            markers = take.markers.sorted()
            screenChanges = [(take.screenStart, false)] + take.events.flatMap {
                [($0, true), ($0 + flashLength, false)]
            }
        }

        func run(into recording: TakeRecording) async throws {
            var interruption = take.interruption
            var isFinished = false
            while !isFinished {
                isFinished = recording.queue.sync {
                    // A live camera would drop this frame. Here the take waits, to run as fast as it can.
                    guard recording.isReadyForPictures else { return false }
                    let time = Double(frame) / frameRate
                    guard time < take.duration else {
                        recording.end()
                        return true
                    }
                    feedSound(until: time, into: recording)
                    feedScreen(until: time, into: recording)
                    feedCamera(at: time, into: recording)
                    feedMarkers(until: time, into: recording)
                    if let due = interruption, time >= due.time {
                        due.action()
                        interruption = nil
                    }
                    return false
                }
                await Task.yield()
            }
        }

        private func isFlashing(at time: Double) -> Bool {
            take.events.contains { time >= $0 - 0.001 && time < $0 + flashLength - 0.001 }
        }

        private func sessionTime(_ time: Double) -> CMTime {
            CMTime(seconds: epoch + time * (1 + take.sessionClockDrift), preferredTimescale: 1_000_000_000)
        }

        private func hostTime(_ time: Double) -> CMTime {
            CMTime(seconds: epoch + time, preferredTimescale: 1_000_000_000)
        }

        private func feedCamera(at time: Double, into recording: TakeRecording) {
            frame += 1
            if let sample = picture(isFlashing(at: time) ? camera.light : camera.dark, at: sessionTime(time)) {
                recording.add(cameraFrame: sample)
            }
        }

        private func feedMarkers(until time: Double, into recording: TakeRecording) {
            while let marker = markers.first, marker + take.markerDelay <= time {
                markers.removeFirst()
                recording.addMarker(at: hostTime(marker), on: host)
            }
        }

        private func feedScreen(until time: Double, into recording: TakeRecording) {
            guard take.recordsScreen else { return }
            if let failure = take.screenFailure, time >= failure {
                return recording.screenStreamFailed("the test stopped it")
            }
            while let change = screenChanges.first, change.time <= time {
                screenChanges.removeFirst()
                if let sample = picture(change.isLight ? screen.light : screen.dark, at: hostTime(change.time)) {
                    recording.add(screenPicture: sample, on: host)
                }
            }
        }

        private func feedSound(until time: Double, into recording: TakeRecording) {
            let microphoneRate = take.microphoneRate * (1 + take.sessionClockDrift) * (1 + take.microphoneDrift)
            while take.hasMicrophone, Double((microphoneBuffer + 1) * bufferFrames) / microphoneRate <= time {
                let start = Double(microphoneBuffer * bufferFrames) / microphoneRate
                if !take.microphoneSilences.contains(where: { $0.contains(start) }),
                   let sample = try? AudioSamples.interleaved(
                    Array(
                        repeating: clicks(from: microphoneBuffer * bufferFrames, rate: microphoneRate),
                        count: take.microphoneChannels
                    ),
                    format: microphoneFormat, at: sessionTime(start)
                   ) {
                    recording.add(microphone: sample)
                }
                microphoneBuffer += 1
            }
            let systemRate = sampleRate * (1 + take.systemAudioDrift)
            while take.recordsScreen, Double((systemBuffer + 1) * bufferFrames) / systemRate <= time {
                let start = Double(systemBuffer * bufferFrames) / systemRate
                if start >= take.screenStart, !take.systemAudioSilences.contains(where: { $0.contains(start) }) {
                    let channel = clicks(from: systemBuffer * bufferFrames, rate: systemRate)
                    if let sample = try? AudioSamples.interleaved([channel, channel], format: systemFormat, at: hostTime(start)) {
                        recording.add(systemAudio: sample, on: host)
                    }
                }
                systemBuffer += 1
            }
        }

        /// A short click, one sample at full level, at each event.
        private func clicks(from first: Int, rate: Double) -> [Float] {
            var samples = [Float](repeating: 0, count: bufferFrames)
            for event in take.events {
                let index = Int((event * rate).rounded()) - first
                if samples.indices.contains(index) { samples[index] = 0.9 }
            }
            return samples
        }
    }

    private static func pixels(luma: UInt8, size: PixelSize) throws -> CVPixelBuffer {
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(
            nil, size.width, size.height, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            [kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary] as CFDictionary, &buffer
        )
        guard let buffer else { throw CancellationError() }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        for (plane, value) in [(0, luma), (1, UInt8(128))] {
            memset(
                CVPixelBufferGetBaseAddressOfPlane(buffer, plane), Int32(value),
                CVPixelBufferGetBytesPerRowOfPlane(buffer, plane) * CVPixelBufferGetHeightOfPlane(buffer, plane)
            )
        }
        return buffer
    }

    private static func picture(_ pixels: CVPixelBuffer, at time: CMTime) -> CMSampleBuffer? {
        var format: CMVideoFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: pixels, formatDescriptionOut: &format)
        guard let format else { return nil }
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: time, decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(
            allocator: nil, imageBuffer: pixels, formatDescription: format, sampleTiming: &timing, sampleBufferOut: &sample
        )
        return sample
    }
}
