import Accelerate
import Foundation

/// Keeps the Mac's system audio in step with the microphone's clock.
///
/// The system audio and the microphone run on different hardware clocks, and
/// a movie writer plays both by sample count, so the system audio would slide
/// against the voice. This resamples it by the tiny amount that keeps each
/// sound at its own time, and gives one unbroken stream from time zero.
/// Lost sound becomes silence.
public struct SystemAudioAligner: Sendable {

    /// A step bigger than this between buffers is lost sound, not drift, in seconds.
    static let gapThreshold = 0.015
    /// How long a timing error takes to be averaged, and to be worked off, in seconds.
    static let errorSmoothing = 0.5
    static let correctionTime = 4.0
    /// The largest speed change: many times what real clocks differ by, and
    /// still too small to hear as pitch (3.5 cents).
    static let maximumCorrection = 0.002

    public let channelCount: Int
    public let sampleRate: Double
    /// Frames given out so far.
    public private(set) var position = 0
    public private(set) var gaps = GapTally()

    /// Input not yet used up, with enough before the read point for the filter.
    private var source: [[Float]]
    /// Where the next output frame lies in `source`.
    private var readPoint = Double(Interpolator.reach)
    /// Input frames per output frame.
    private var step = 1.0
    private var error = 0.0
    private var hasSound = false
    private let interpolator = Interpolator()

    public init(channelCount: Int, sampleRate: Double) {
        self.channelCount = channelCount
        self.sampleRate = sampleRate
        source = Array(repeating: Array(repeating: 0, count: Interpolator.reach), count: channelCount)
    }

    /// Takes a buffer (one array per channel) that starts at `time` seconds
    /// into the take, and returns the frames that are ready.
    public mutating func append(_ input: [[Float]], at time: Double) -> [[Float]] {
        guard input.count == channelCount, let frames = input.first?.count, frames > 0 else { return emptyOutput }
        let newError = time * sampleRate - nextInputPosition
        let jump = newError - error
        var dropped = 0
        if !hasSound || abs(jump) > Self.gapThreshold * sampleRate {
            let missing = Int(jump.rounded())
            dropped = min(frames, max(0, -missing))
            if missing > 0 {
                gaps.add(seconds: Double(missing) / sampleRate)
                appendSilence(missing)
            }
        } else {
            error += jump * min(1, Double(frames) / sampleRate / Self.errorSmoothing)
            let correction = error / (Self.correctionTime * sampleRate)
            step = 1 / (1 + min(Self.maximumCorrection, max(-Self.maximumCorrection, correction)))
        }
        if dropped < frames {
            hasSound = true
            gaps.soundArrived()
            for channel in 0..<channelCount {
                source[channel].append(contentsOf: input[channel][dropped...])
            }
        }
        return render(toFrame: .max)
    }

    /// Returns the frames up to `frame`, with silence for what has not
    /// arrived. At the take's end, the last buffer's shortfall is not a gap.
    public mutating func fill(toFrame frame: Int, isEnd: Bool = false) -> [[Float]] {
        guard frame > position else { return emptyOutput }
        let needed = Int((readPoint + Double(frame - position) * step).rounded(.up)) + Interpolator.reach + 1
        let silence = needed - source[0].count
        if silence > 0 {
            if !isEnd {
                gaps.add(seconds: Double(silence) / sampleRate)
            }
            appendSilence(silence)
        }
        return render(toFrame: frame)
    }

    /// The output position the next input frame would land on.
    private var nextInputPosition: Double {
        Double(position) + (Double(source[0].count) - readPoint) / step
    }

    private var emptyOutput: [[Float]] {
        Array(repeating: [], count: channelCount)
    }

    private mutating func appendSilence(_ frames: Int) {
        for channel in 0..<channelCount {
            source[channel].append(contentsOf: repeatElement(0, count: frames))
        }
    }

    private mutating func render(toFrame limit: Int) -> [[Float]] {
        let available = Int(((Double(source[0].count - Interpolator.reach) - readPoint) / step).rounded(.up))
        let count = max(0, min(available, limit - position))
        guard count > 0 else { return emptyOutput }
        let output = source.map { interpolator.read($0, from: readPoint, step: step, count: count) }
        position += count
        readPoint += Double(count) * step
        let used = max(0, Int(readPoint) - Interpolator.reach)
        for channel in 0..<channelCount {
            source[channel].removeFirst(used)
        }
        readPoint -= Double(used)
        return output
    }
}

/// Reads a signal between its samples with a windowed sinc filter.
private struct Interpolator: Sendable {

    /// Samples needed on each side of the read point.
    static let reach = 16
    private static let width = 2 * reach
    private static let phases = 512

    /// One row of filter weights for each phase, and one more to interpolate towards.
    private let weights: [Float]

    init() {
        var weights: [Float] = []
        for phase in 0...Self.phases {
            let fraction = Double(phase) / Double(Self.phases)
            let row = (0..<Self.width).map { Self.weight(at: Double($0 - Self.reach + 1) - fraction) }
            let sum = row.reduce(0, +)
            weights += row.map { Float($0 / sum) }
        }
        self.weights = weights
    }

    private static func weight(at x: Double) -> Double {
        guard abs(x) < Double(reach) else { return 0 }
        guard abs(x) > 1e-9 else { return 1 }
        // A Blackman window, which keeps the error well below hearing.
        let turn = Double.pi * x / Double(reach)
        let window = 0.42 + 0.5 * cos(turn) + 0.08 * cos(2 * turn)
        return sin(Double.pi * x) / (Double.pi * x) * window
    }

    /// `count` samples of `signal`, the first at `start` and each `step` further on.
    func read(_ signal: [Float], from start: Double, step: Double, count: Int) -> [Float] {
        var output = [Float](repeating: 0, count: count)
        var row = [Float](repeating: 0, count: Self.width)
        let width = vDSP_Length(Self.width)
        signal.withUnsafeBufferPointer { signal in
            weights.withUnsafeBufferPointer { weights in
                guard let samples = signal.baseAddress, let table = weights.baseAddress else { return }
                for index in 0..<count {
                    let point = start + Double(index) * step
                    let whole = Int(point)
                    let phase = (point - Double(whole)) * Double(Self.phases)
                    var blend = Float(phase - phase.rounded(.down))
                    let lower = table + Int(phase) * Self.width
                    vDSP_vintb(lower, 1, lower + Self.width, 1, &blend, &row, 1, width)
                    vDSP_dotpr(samples + whole - Self.reach + 1, 1, row, 1, &output[index], width)
                }
            }
        }
        return output
    }
}
