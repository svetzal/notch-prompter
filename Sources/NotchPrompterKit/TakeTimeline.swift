import Foundation

/// How a take's files are kept on one timeline.
///
/// A movie writer lays audio down by counting samples. It ignores the
/// timestamps on the buffers, so it hides neither a gap nor a clock that
/// runs fast or slow. The microphone's sample count is therefore the only
/// clock a take can have: every picture, and the system audio, is placed by
/// asking where the microphone's count was at that moment.
public enum TakeTimeline {

    /// How far a track may fall behind before it is filled in.
    public static let fillAfter = 2.0
    /// How far behind the present a fill stops, so media that is only late still fits.
    public static let fillLag = 1.0

    /// Where to fill a track to, when nothing has arrived for it past `position`.
    ///
    /// A track that gets nothing holds back the whole file, because the
    /// writer interleaves its tracks. Times are seconds into the take.
    public static func fillTarget(position: Double, now: Double) -> Double? {
        now - position > fillAfter ? now - fillLag : nil
    }

    /// The take's length in audio frames: long enough for everything written to any file.
    public static func endFrame(microphoneFrames: Int, pictureEnds: [Double], sampleRate: Double) -> Int {
        pictureEnds.reduce(microphoneFrames) { max($0, Int(($1 * sampleRate).rounded(.up))) }
    }
}

/// Silence put in for sound that never arrived.
public struct GapTally: Codable, Equatable, Sendable {

    public private(set) var count = 0
    public private(set) var seconds = 0.0
    private var isInGap = false

    private enum CodingKeys: String, CodingKey {
        case count, seconds
    }

    public init(count: Int = 0, seconds: Double = 0) {
        self.count = count
        self.seconds = seconds
    }

    public var isEmpty: Bool { seconds == 0 }

    /// Adds silence. Silence that follows silence is the same gap.
    mutating func add(seconds: Double) {
        if !isInGap {
            count += 1
            isInGap = true
        }
        self.seconds += seconds
    }

    mutating func soundArrived() {
        isInGap = false
    }
}

/// Chooses the one moment that is time zero in every file of a take.
///
/// It is a camera frame's time, so the camera file opens on a picture, and
/// the microphone must already be running by then, so it also opens on sound.
public struct TakeStart: Equatable, Sendable {

    /// How long to wait for a microphone that gives nothing, in seconds of camera frames.
    static let patience = 1.0

    private let expectsMicrophone: Bool
    private var firstSound: Double?
    private var firstFrame: Double?

    public init(expectsMicrophone: Bool) {
        self.expectsMicrophone = expectsMicrophone
    }

    /// Sound arrived that starts at `time`, on the capture session's clock.
    public mutating func soundArrived(at time: Double) {
        firstSound = firstSound ?? time
    }

    /// A camera frame arrived. Returns the take's time zero if the take starts with it.
    public mutating func frameArrived(at time: Double) -> Double? {
        let first = firstFrame ?? time
        firstFrame = first
        guard expectsMicrophone else { return time }
        if let firstSound, firstSound <= time { return time }
        return time - first >= Self.patience ? time : nil
    }
}

/// The take's master clock: the count of microphone frames written so far.
///
/// Each buffer's timestamp is compared with the count. A jump is sound that
/// was lost, and becomes silence. A slow change is the difference between
/// the microphone's clock and the capture session's clock. It is followed,
/// never corrected in the audio, and ``takeTime(at:)`` gives it to pictures.
public struct MicrophoneTimeline: Equatable, Sendable {

    /// What to write for one buffer: silence first, then the buffer without its first frames.
    public struct Placement: Equatable, Sendable {
        public let silence: Int
        public let dropped: Int
    }

    /// A step between two buffers bigger than this is lost sound, not clock drift, in seconds.
    static let gapThreshold = 0.005
    /// How quickly the clock difference is followed, in seconds.
    static let smoothing = 1.0

    public let sampleRate: Double
    /// Time zero, on the capture session's clock, in seconds.
    public let origin: Double
    /// Frames written so far, silence included.
    public private(set) var position = 0
    public private(set) var gaps = GapTally()
    /// How far the session's clock has moved ahead of the count, in seconds.
    public private(set) var clockOffset = 0.0
    private var hasSound = false

    public init(sampleRate: Double, origin: Double) {
        self.sampleRate = sampleRate
        self.origin = origin
    }

    /// Seconds into the take for a moment on the session's clock.
    public func takeTime(at time: Double) -> Double {
        time - origin - clockOffset
    }

    /// Places a buffer of `frames` that starts at `time` on the session's clock.
    public mutating func place(bufferAt time: Double, frames: Int) -> Placement {
        let step = takeTime(at: time) - Double(position) / sampleRate
        var silence = 0
        var dropped = 0
        if !hasSound || abs(step) > Self.gapThreshold {
            let missing = Int((step * sampleRate).rounded())
            silence = max(0, missing)
            dropped = min(frames, max(0, -missing))
        } else {
            clockOffset += step * min(1, Double(frames) / sampleRate / Self.smoothing)
        }
        if silence > 0 {
            gaps.add(seconds: Double(silence) / sampleRate)
        }
        if dropped < frames {
            hasSound = true
            gaps.soundArrived()
        }
        position += silence + frames - dropped
        return Placement(silence: silence, dropped: dropped)
    }

    /// Counts silence up to `frame`, and returns how many frames of it to
    /// write. At the take's end, the last buffer's shortfall is not a gap.
    public mutating func fill(toFrame frame: Int, isEnd: Bool = false) -> Int {
        let silence = max(0, frame - position)
        if silence > 0, !isEnd {
            gaps.add(seconds: Double(silence) / sampleRate)
        }
        position += silence
        return silence
    }
}

/// Places the screen's pictures on the take's timeline.
///
/// The system sends a picture only when the screen changes. The first one is
/// moved back to time zero, so the file has a picture from the start, and
/// the last one is written again while nothing changes.
public struct ScreenPictureTimeline: Equatable, Sendable {

    /// The least time between two pictures, in seconds.
    static let minimumStep = 1.0 / 240
    /// How long the closing picture shows, in seconds.
    static let closingLength = 1.0 / 30
    /// How long a take waits for the first picture before it gives up on the screen, in seconds.
    public static let firstPicturePatience = 10.0

    /// When the last picture written shows, in seconds into the take.
    public private(set) var lastWritten: Double?
    /// When the picture shown at time zero was really taken.
    public private(set) var firstPictureAt: Double?
    /// Pictures that arrived after a later time was already written.
    public private(set) var lateCount = 0

    public init() {}

    /// The time to write a picture taken at `time`. A late one is still
    /// written, a little after the last, because it may be what the screen
    /// goes on showing.
    public mutating func write(pictureTakenAt time: Double) -> Double {
        guard let last = lastWritten else {
            firstPictureAt = max(0, time)
            lastWritten = 0
            return 0
        }
        if time <= last { lateCount += 1 }
        let placed = max(time, last + Self.minimumStep)
        lastWritten = placed
        return placed
    }

    /// When to write the last picture again, if the screen has been still for a while.
    public mutating func repeatTime(now: Double) -> Double? {
        guard let last = lastWritten, let time = TakeTimeline.fillTarget(position: last, now: now) else { return nil }
        lastWritten = time
        return time
    }

    /// When to write the last picture one more time, so that the file shows
    /// it right up to `end`. `nil` before the first picture.
    public mutating func closingTime(end: Double) -> Double? {
        guard let last = lastWritten else { return nil }
        let time = max(last + Self.minimumStep, end - Self.closingLength)
        guard time < end else { return nil }
        lastWritten = time
        return time
    }

    /// Whether to give up on a screen that has not given a picture.
    public func isOverdue(now: Double) -> Bool {
        lastWritten == nil && now > Self.firstPicturePatience
    }
}
