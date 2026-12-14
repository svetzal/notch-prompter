import AVFoundation
import UniformTypeIdentifiers

/// One movie being written: a video track, and audio tracks that start at
/// time zero and have no breaks.
///
/// Used only on the queue of the ``TakeRecording`` that owns it, which is
/// what makes `@unchecked Sendable` honest. It writes what it is given at
/// the times it is given. The Kit decides those times.
final class MovieWriter: @unchecked Sendable {

    struct AudioTrack {
        let name: String
        let settings: [String: Any]
    }

    enum WriterError: LocalizedError {
        case refused(String)

        var errorDescription: String? {
            switch self {
            case .refused(let what): "The movie file cannot hold \(what)."
            }
        }
    }

    /// Fine enough for one audio frame at 48 kHz, so both movies of a take end at the same instant.
    static let timeScale: CMTimeScale = 48_000
    /// How much of a movie a crash can cost, in seconds.
    private static let fragmentInterval = 10.0
    private static let catchUpInterval = DispatchTimeInterval.milliseconds(10)

    private let writer: AVAssetWriter
    private let video: AVAssetWriterInput
    private let audio: [AVAssetWriterInput]
    /// Sound the writer was not ready for. Sound is never dropped, because
    /// everything after it would play early.
    private var waitingAudio: [[CMSampleBuffer]]
    private var closingPicture: CMSampleBuffer?

    init(url: URL, videoSettings: [String: Any], audioTracks: [AudioTrack]) throws {
        writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        writer.movieTimeScale = Self.timeScale
        writer.movieFragmentInterval = CMTime(seconds: Self.fragmentInterval, preferredTimescale: 600)
        video = try Self.input(.video, videoSettings, for: writer, describedAs: "this video")
        video.mediaTimeScale = Self.timeScale
        writer.add(video)
        var inputs: [AVAssetWriterInput] = []
        for track in audioTracks {
            let input = try Self.input(.audio, track.settings, for: writer, describedAs: "the \(track.name.lowercased()) sound")
            let title = AVMutableMetadataItem()
            title.identifier = .quickTimeUserDataTrackName
            title.value = track.name as NSString
            input.metadata = [title]
            writer.add(input)
            inputs.append(input)
        }
        audio = inputs
        waitingAudio = Array(repeating: [], count: inputs.count)
        guard writer.startWriting() else { throw writer.error ?? WriterError.refused("a recording") }
        writer.startSession(atSourceTime: .zero)
    }

    /// Whether a QuickTime movie can be written with these settings.
    static func accepts(_ settings: [String: Any], for type: AVMediaType) -> Bool {
        AVAssetWriter(contentType: .quickTimeMovie).canApply(outputSettings: settings, forMediaType: type)
    }

    /// Checks before it makes the input, because an input raises an
    /// Objective-C exception for settings it does not accept.
    private static func input(
        _ type: AVMediaType, _ settings: [String: Any], for writer: AVAssetWriter, describedAs what: String
    ) throws -> AVAssetWriterInput {
        guard writer.canApply(outputSettings: settings, forMediaType: type) else { throw WriterError.refused(what) }
        let input = AVAssetWriterInput(mediaType: type, outputSettings: settings)
        input.expectsMediaDataInRealTime = true
        guard writer.canAdd(input) else { throw WriterError.refused(what) }
        return input
    }

    /// Why writing stopped, if it did.
    var failure: String? {
        writer.status == .failed ? writer.error?.localizedDescription ?? "unknown error" : nil
    }

    var isReadyForVideo: Bool {
        writer.status == .writing && video.isReadyForMoreMediaData
    }

    func appendVideo(_ sample: CMSampleBuffer) -> Bool {
        isReadyForVideo && video.append(sample)
    }

    func appendAudio(_ sample: CMSampleBuffer, toTrack track: Int) {
        waitingAudio[track].append(sample)
        writeWaitingAudio(track)
    }

    private func writeWaitingAudio(_ track: Int) {
        var written = 0
        while written < waitingAudio[track].count, writer.status == .writing, audio[track].isReadyForMoreMediaData,
              audio[track].append(waitingAudio[track][written]) {
            written += 1
        }
        waitingAudio[track].removeFirst(written)
    }

    /// Writes `closingPicture`, if there is one, and closes the movie at
    /// `end`. `completion` runs on `queue` with the reason it failed, or
    /// `nil` for a complete movie.
    func finish(
        at end: CMTime, closingPicture: CMSampleBuffer? = nil, on queue: DispatchQueue,
        completion: @escaping @Sendable (String?) -> Void
    ) {
        self.closingPicture = closingPicture
        writeWhatWaits(thenEndAt: end, on: queue, completion: completion)
    }

    private func writeWhatWaits(
        thenEndAt end: CMTime, on queue: DispatchQueue, completion: @escaping @Sendable (String?) -> Void
    ) {
        audio.indices.forEach(writeWaitingAudio)
        if let picture = closingPicture, appendVideo(picture) {
            closingPicture = nil
        }
        guard writer.status == .writing else {
            return completion(failure ?? "the movie was not open")
        }
        guard closingPicture == nil, waitingAudio.allSatisfy(\.isEmpty) else {
            // The writer is catching up. It becomes ready, or it fails.
            return queue.asyncAfter(deadline: .now() + Self.catchUpInterval) { [self] in
                writeWhatWaits(thenEndAt: end, on: queue, completion: completion)
            }
        }
        video.markAsFinished()
        audio.forEach { $0.markAsFinished() }
        writer.endSession(atSourceTime: end)
        writer.finishWriting { [self] in
            queue.async { [self] in
                completion(writer.status == .completed ? nil : failure ?? "unknown error")
            }
        }
    }
}
