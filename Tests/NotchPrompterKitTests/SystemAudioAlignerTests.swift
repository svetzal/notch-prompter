import Foundation
import Testing
@testable import NotchPrompterKit

@Suite("System audio alignment")
struct SystemAudioAlignerTests {

    private static let rate = 48_000.0
    private static let frames = 960

    @Test("sound on the same clock comes out unchanged, at its own time")
    func unchanged() {
        var aligner = SystemAudioAligner(channelCount: 2, sampleRate: Self.rate)
        var output: [[Float]] = [[], []]
        for buffer in 0..<50 {
            let left = tone(1_000, from: buffer * Self.frames, speed: 1)
            let right = tone(15_000, from: buffer * Self.frames, speed: 1)
            collect(aligner.append([left, right], at: Double(buffer * Self.frames) / Self.rate), into: &output)
        }
        #expect(output[0].count == aligner.position)
        #expect(largestError(output[0], against: tone(1_000, from: 0, count: output[0].count, speed: 1)) < 1e-4)
        #expect(largestError(output[1], against: tone(15_000, from: 0, count: output[1].count, speed: 1)) < 1e-4)
    }

    @Test("sound from a clock that runs at another speed stays at its own time, without gaps", arguments: [
        100e-6, -100e-6
    ])
    func drifting(drift: Double) {
        var aligner = SystemAudioAligner(channelCount: 1, sampleRate: Self.rate)
        // The device makes samples faster by `drift`, so sample n belongs to time n / (rate * (1 + drift)).
        let deviceRate = Self.rate * (1 + drift)
        let click = 590.0
        var clickPlaysAt: Double?
        for buffer in 0..<30_000 {
            var samples = [Float](repeating: 0, count: Self.frames)
            let index = Int((click * deviceRate).rounded()) - buffer * Self.frames
            if samples.indices.contains(index) { samples[index] = 1 }
            let before = aligner.position
            let output = aligner.append([samples], at: Double(buffer * Self.frames) / deviceRate)[0]
            if let peak = output.indices.max(by: { abs(output[$0]) < abs(output[$1]) }), abs(output[peak]) > 0.5 {
                clickPlaysAt = Double(before + peak) / Self.rate
            }
        }
        // Uncorrected, ten minutes at this speed is 59 ms.
        #expect(abs((clickPlaysAt ?? 0) - click) < 0.001)
        #expect(aligner.gaps.isEmpty)
    }

    @Test("a lost buffer becomes silence, and the sound after it keeps its time")
    func lostBuffer() {
        var aligner = SystemAudioAligner(channelCount: 1, sampleRate: Self.rate)
        let loud = [Float](repeating: 0.5, count: Self.frames)
        var output: [[Float]] = [[]]
        for buffer in [0, 1, 3, 4] {
            collect(aligner.append([loud], at: Double(buffer * Self.frames) / Self.rate), into: &output)
        }
        #expect(aligner.gaps.count == 1)
        #expect(abs(aligner.gaps.seconds - 0.02) < 0.0001)
        #expect(abs(output[0][Int(2.5 * Double(Self.frames))]) < 0.001)
        #expect(abs(output[0][Int(3.5 * Double(Self.frames))] - 0.5) < 0.001)
    }

    @Test("a quiet source is filled with silence to the frame asked for, and late sound is cut to fit")
    func fill() {
        var aligner = SystemAudioAligner(channelCount: 2, sampleRate: Self.rate)
        #expect(aligner.fill(toFrame: 48_000)[1].count == 48_000)
        #expect(aligner.position == 48_000)
        let loud = [Float](repeating: 0.5, count: 48_000)
        var output: [[Float]] = [[], []]
        collect(aligner.append([loud, loud], at: 0.5), into: &output)
        collect(aligner.fill(toFrame: 72_000, isEnd: true), into: &output)
        #expect(aligner.position == 72_000)
        #expect(output[0].count == 24_000)
        #expect(abs(output[0][12_000] - 0.5) < 0.001)
    }

    private func tone(_ frequency: Double, from first: Int, count: Int = frames, speed: Double) -> [Float] {
        (first..<(first + count)).map { Float(sin(2 * .pi * frequency * Double($0) * speed / Self.rate)) }
    }

    private func collect(_ new: [[Float]], into output: inout [[Float]]) {
        for channel in output.indices { output[channel] += new[channel] }
    }

    /// Leaves out the first few samples, where the filter still reaches into the silence before the take.
    private func largestError(_ lhs: [Float], against rhs: [Float]) -> Float {
        zip(lhs, rhs).dropFirst(32).map { abs($0 - $1) }.max() ?? .infinity
    }
}
