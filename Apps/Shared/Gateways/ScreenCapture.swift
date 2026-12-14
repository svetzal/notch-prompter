import AppKit
import AVFoundation
import NotchPrompterKit
@preconcurrency import ScreenCaptureKit

enum ScreenCaptureError: LocalizedError {
    case displayNotFound
    case prompterNotFound

    var errorDescription: String? {
        switch self {
        case .displayNotFound: "the display is no longer connected"
        case .prompterNotFound: "the prompter could not be kept out of the recording"
        }
    }
}

/// Reads and asks for the Screen & System Audio Recording permission.
enum ScreenAccess {

    /// Whether access is on. This never asks for it.
    static var isGranted: Bool { CGPreflightScreenCaptureAccess() }

    /// Asks for access. The system shows its prompt once, and not again after a refusal.
    static func request() -> Bool { CGRequestScreenCaptureAccess() }
}

/// Streams one display, and the Mac's own sound, into one take.
@MainActor
final class ScreenCapture {

    private static let framesPerSecond: CMTimeScale = 30

    private var stream: SCStream?
    /// The stream holds its delegate weakly.
    private var receiver: ScreenStreamReceiver?
    /// Whether the take still wants its screen. Guards against a stop that
    /// arrives while the stream is still starting.
    private var isWanted = true

    /// Starts the stream, without the window `prompter` in the picture.
    func start(display id: CGDirectDisplayID, excluding prompter: CGWindowID?, into recording: TakeRecording) async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        guard let display = content.displays.first(where: { $0.displayID == id }) else {
            throw ScreenCaptureError.displayNotFound
        }
        let excluded = content.windows.filter { $0.windowID == prompter }
        guard prompter == nil || !excluded.isEmpty else { throw ScreenCaptureError.prompterNotFound }
        let filter = SCContentFilter(display: display, excludingWindows: excluded)
        let receiver = ScreenStreamReceiver(recording: recording)
        let stream = SCStream(filter: filter, configuration: Self.configuration(for: filter), delegate: receiver)
        try stream.addStreamOutput(receiver, type: .screen, sampleHandlerQueue: recording.queue)
        try stream.addStreamOutput(receiver, type: .audio, sampleHandlerQueue: recording.queue)
        guard isWanted else { return }
        self.receiver = receiver
        self.stream = stream
        try await stream.startCapture()
        if !isWanted {
            try? await stream.stopCapture()
        }
    }

    func stop() async {
        isWanted = false
        // Fails when the stream is not running, which is what is wanted.
        try? await stream?.stopCapture()
    }

    private static func configuration(for filter: SCContentFilter) -> SCStreamConfiguration {
        let size = PixelSize(points: filter.contentRect.size, scale: Double(filter.pointPixelScale))
        let configuration = SCStreamConfiguration()
        configuration.width = size.width
        configuration.height = size.height
        configuration.captureResolution = .best
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: framesPerSecond)
        configuration.queueDepth = 8
        configuration.showsCursor = true
        // Video-ready pixels in the colours that ScreenMovie tags the file with.
        configuration.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        configuration.colorMatrix = kCVImageBufferYCbCrMatrix_ITU_R_709_2
        configuration.colorSpaceName = CGColorSpace.itur_709
        configuration.capturesAudio = true
        configuration.sampleRate = Int(ScreenMovie.sampleRate)
        configuration.channelCount = 2
        return configuration
    }
}

/// Passes the stream's samples to the take, on the take's queue.
private final class ScreenStreamReceiver: NSObject, SCStreamOutput, SCStreamDelegate, Sendable {

    private let recording: TakeRecording

    init(recording: TakeRecording) {
        self.recording = recording
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard sampleBuffer.isValid else { return }
        let clock = stream.synchronizationClock ?? CMClockGetHostTimeClock()
        switch type {
        case .screen where Self.hasNewPicture(sampleBuffer): recording.add(screenPicture: sampleBuffer, on: clock)
        case .audio: recording.add(systemAudio: sampleBuffer, on: clock)
        default: break
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: any Error) {
        let reason = error.localizedDescription
        recording.queue.async { [recording] in recording.screenStreamFailed(reason) }
    }

    /// The stream also reports that nothing changed, with no picture.
    private static func hasNewPicture(_ sample: CMSampleBuffer) -> Bool {
        let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]]
        let status = (attachments?.first?[.status] as? Int).flatMap(SCFrameStatus.init(rawValue:))
        return (status == .complete || status == .started) && sample.imageBuffer != nil
    }
}
