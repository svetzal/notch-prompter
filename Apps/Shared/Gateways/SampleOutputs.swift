import AVFoundation
import NotchPrompterKit

/// The capture session's video and audio data outputs, and the take that
/// gets their samples.
///
/// The outputs run as long as the session does. Between takes nothing is
/// listening, and the samples are let go. `recording` is touched only on
/// `queue`, where every sample arrives. The outputs' own settings are
/// touched only on the session's queue. That confinement is what makes
/// `@unchecked Sendable` honest.
final class SampleOutputs: NSObject, @unchecked Sendable {

    /// Where samples arrive and takes are written.
    let queue = DispatchQueue(label: "com.mojility.notch-prompter.samples", qos: .userInitiated)

    private static let audioSampleRate = 48_000.0
    private static let audioBitRatePerChannel = 128_000

    private let video = AVCaptureVideoDataOutput()
    private let audio = AVCaptureAudioDataOutput()
    private var recording: TakeRecording?

    // MARK: - On the session's queue

    /// Adds the outputs to the session. Call inside a configuration block.
    func add(to session: AVCaptureSession) {
        for output in [video, audio] where !session.outputs.contains(output) && session.canAddOutput(output) {
            session.addOutput(output)
        }
        // A take would rather use more memory for a moment than lose a frame.
        video.alwaysDiscardsLateVideoFrames = false
        video.setSampleBufferDelegate(self, queue: queue)
        audio.setSampleBufferDelegate(self, queue: queue)
    }

    /// Asks for pictures the encoder takes without converting them, the
    /// right way round, and for the voice at 48 kHz, the rate video tools
    /// expect. Call when an input has changed, inside the configuration block.
    func configure(microphone: AVCaptureDevice?) {
        let pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        if video.availableVideoPixelFormatTypes.contains(pixelFormat) {
            video.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: pixelFormat]
        }
        if let connection = video.connection(with: .video), connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = false
        }
        audio.audioSettings = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: Self.audioSampleRate,
            AVNumberOfChannelsKey: Self.channels(of: microphone),
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsNonInterleaved: false,
            AVLinearPCMIsBigEndianKey: false
        ]
    }

    /// What a take needs to know about the session before it starts.
    /// Encoder settings are the ones AVFoundation recommends for this
    /// session, which it documents as matching its own movie files.
    func setup(
        cameraURL: URL, screenURL: URL?, format: VideoFormat, microphone: AVCaptureDevice?, clock: CMClock
    ) throws -> TakeRecording.Setup {
        let plain: [String: Any] = [AVVideoCodecKey: AVVideoCodecType.h264.rawValue]
        let recommended = video.recommendedVideoSettingsForAssetWriter(writingTo: .mov) ?? plain
        return TakeRecording.Setup(
            cameraURL: cameraURL,
            screenURL: screenURL,
            format: format,
            videoSettings: MovieWriter.accepts(recommended, for: .video) ? recommended : plain,
            microphone: try microphone.map(microphoneSetup),
            clock: clock
        )
    }

    private func microphoneSetup(for device: AVCaptureDevice) throws -> TakeRecording.MicrophoneSetup {
        let channels = Self.channels(of: device)
        let plain: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: Self.audioSampleRate,
            AVNumberOfChannelsKey: channels,
            AVEncoderBitRateKey: Self.audioBitRatePerChannel * channels
        ]
        var settings = audio.recommendedAudioSettingsForAssetWriter(writingTo: .mov) ?? plain
        settings[AVSampleRateKey] = Self.audioSampleRate
        return TakeRecording.MicrophoneSetup(
            settings: MovieWriter.accepts(settings, for: .audio) ? settings : plain,
            format: try AudioSamples.format(sampleRate: Self.audioSampleRate, channels: channels)
        )
    }

    /// The microphone's channels, kept as mono or stereo.
    private static func channels(of microphone: AVCaptureDevice?) -> Int {
        let channels = microphone?.activeFormat.formatDescription.audioStreamBasicDescription?.mChannelsPerFrame ?? 1
        return min(max(1, Int(channels)), 2)
    }

    // MARK: - Takes

    /// Gives every sample from now on to `recording`.
    func begin(_ recording: TakeRecording) {
        queue.async { self.recording = recording }
    }

    /// Marks a moment on the host clock in the take under way, if there is one.
    func addMarker(at moment: CMTime) {
        queue.async { self.recording?.addMarker(at: moment, on: CMClockGetHostTimeClock()) }
    }

    /// Ends the take under way, if there is one. `note` says why, when nobody asked for it.
    func endRecording(note: String? = nil) {
        queue.async {
            self.recording?.end(note: note)
            self.recording = nil
        }
    }
}

extension SampleOutputs: AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureAudioDataOutputSampleBufferDelegate {

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        if output === video {
            recording?.add(cameraFrame: sampleBuffer)
        } else {
            recording?.add(microphone: sampleBuffer)
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didDrop sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        recording?.cameraFrameWasDropped()
    }
}
