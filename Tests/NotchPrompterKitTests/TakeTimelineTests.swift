import Foundation
import Testing
@testable import NotchPrompterKit

@Suite("Take start")
struct TakeStartTests {

    @Test("time zero is the first camera frame that the microphone already covers")
    func waitsForSound() {
        var start = TakeStart(expectsMicrophone: true)
        #expect(start.frameArrived(at: 10.00) == nil)
        start.soundArrived(at: 10.02)
        start.soundArrived(at: 10.04)
        #expect(start.frameArrived(at: 10.01) == nil)
        #expect(start.frameArrived(at: 10.03) == 10.03)
    }

    @Test("a microphone that gives nothing holds the take back for a second at most")
    func silentMicrophone() {
        var start = TakeStart(expectsMicrophone: true)
        #expect(start.frameArrived(at: 10) == nil)
        #expect(start.frameArrived(at: 10.9) == nil)
        #expect(start.frameArrived(at: 11) == 11)
    }

    @Test("without a microphone the take starts with its first frame")
    func noMicrophone() {
        var start = TakeStart(expectsMicrophone: false)
        #expect(start.frameArrived(at: 10) == 10)
    }
}

@Suite("Microphone timeline")
struct MicrophoneTimelineTests {

    private static let rate = 48_000.0
    private static let frames = 512

    @Test("sound from before time zero is cut off, so the first sample written is the one at zero")
    func trimsTheStart() {
        var timeline = MicrophoneTimeline(sampleRate: Self.rate, origin: 100)
        #expect(timeline.place(bufferAt: 100 - 600 / Self.rate, frames: 512) == .init(silence: 0, dropped: 512))
        #expect(timeline.place(bufferAt: 100 - 88 / Self.rate, frames: 512) == .init(silence: 0, dropped: 88))
        #expect(timeline.position == 424)
        #expect(timeline.gaps.isEmpty)
    }

    @Test("a microphone that starts late gets silence up to its first sound")
    func lateStart() {
        var timeline = MicrophoneTimeline(sampleRate: Self.rate, origin: 100)
        #expect(timeline.place(bufferAt: 100.001, frames: 512) == .init(silence: 48, dropped: 0))
        #expect(timeline.position == 560)
    }

    @Test("over 40 minutes of clock drift no sound is cut or added, and pictures are placed on the sample count", arguments: [
        50e-6, -50e-6, 300e-6
    ])
    func followsDrift(drift: Double) {
        var timeline = MicrophoneTimeline(sampleRate: Self.rate, origin: 100)
        let buffers = Int(40 * 60 * Self.rate) / Self.frames
        var changes = 0
        for buffer in 0..<buffers {
            let count = Double(buffer * Self.frames) / Self.rate
            let placement = timeline.place(bufferAt: 100 + count * (1 + drift), frames: Self.frames)
            if placement != .init(silence: 0, dropped: 0) { changes += 1 }
        }
        #expect(changes == 0)
        // A picture taken with the last sample shows with it.
        let last = Double(timeline.position) / Self.rate
        #expect(abs(timeline.takeTime(at: 100 + last * (1 + drift)) - last) < 0.001)
    }

    @Test("timestamps that shake by a millisecond neither cut sound nor shake the pictures")
    func jitter() {
        var timeline = MicrophoneTimeline(sampleRate: Self.rate, origin: 0)
        for buffer in 0..<5_000 {
            let shake = buffer.isMultiple(of: 2) ? 0.001 : -0.001
            let time = Double(buffer * Self.frames) / Self.rate + (buffer == 0 ? 0 : shake)
            #expect(timeline.place(bufferAt: time, frames: Self.frames) == .init(silence: 0, dropped: 0))
        }
        #expect(abs(timeline.clockOffset) < 0.0001)
    }

    @Test("a lost buffer becomes silence of the same length")
    func lostBuffer() {
        var timeline = MicrophoneTimeline(sampleRate: Self.rate, origin: 0)
        _ = timeline.place(bufferAt: 0, frames: 512)
        #expect(timeline.place(bufferAt: 1_024 / Self.rate, frames: 512) == .init(silence: 512, dropped: 0))
        #expect(timeline.position == 1_536)
        #expect(timeline.gaps.count == 1)
        #expect(abs(timeline.gaps.seconds - 512 / Self.rate) < 1e-9)
    }

    @Test("silence filled in while the microphone is quiet is one gap, and the sound comes back at its own time")
    func stall() {
        var timeline = MicrophoneTimeline(sampleRate: Self.rate, origin: 0)
        _ = timeline.place(bufferAt: 0, frames: 48_000)
        #expect(timeline.fill(toFrame: 96_000) == 48_000)
        #expect(timeline.fill(toFrame: 144_000) == 48_000)
        #expect(timeline.place(bufferAt: 3.5, frames: 48_000) == .init(silence: 24_000, dropped: 0))
        #expect(timeline.position == 216_000)
        #expect(timeline.gaps.count == 1)
        #expect(timeline.gaps.seconds == 2.5)
    }

    @Test("the last buffer's shortfall at the end of a take is not a gap")
    func endIsNotAGap() {
        var timeline = MicrophoneTimeline(sampleRate: Self.rate, origin: 0)
        _ = timeline.place(bufferAt: 0, frames: 512)
        #expect(timeline.fill(toFrame: 800, isEnd: true) == 288)
        #expect(timeline.gaps.isEmpty)
    }
}

@Suite("Screen pictures")
struct ScreenPictureTimelineTests {

    @Test("the first picture shows from time zero, and the take remembers when it was really taken")
    func firstPicture() {
        var pictures = ScreenPictureTimeline()
        #expect(pictures.write(pictureTakenAt: 0.7) == 0)
        #expect(pictures.firstPictureAt == 0.7)
        #expect(pictures.write(pictureTakenAt: 0.8) == 0.8)
    }

    @Test("a still screen's picture is written again, never past the time a late picture could have")
    func stillScreen() {
        var pictures = ScreenPictureTimeline()
        _ = pictures.write(pictureTakenAt: 0)
        #expect(pictures.repeatTime(now: 1.9) == nil)
        #expect(pictures.repeatTime(now: 2.5) == 1.5)
        #expect(pictures.repeatTime(now: 3.4) == nil)
        #expect(pictures.write(pictureTakenAt: 2.4) == 2.4)
        #expect(pictures.lateCount == 0)
    }

    @Test("a picture that comes too late still shows, because the screen may stay that way")
    func latePicture() {
        var pictures = ScreenPictureTimeline()
        _ = pictures.write(pictureTakenAt: 0)
        _ = pictures.write(pictureTakenAt: 5)
        let placed = pictures.write(pictureTakenAt: 4.9)
        #expect(placed > 5 && placed < 5.01)
        #expect(pictures.lateCount == 1)
    }

    @Test("the last picture is written again just before the end, and never after it")
    func closing() throws {
        var pictures = ScreenPictureTimeline()
        #expect(pictures.closingTime(end: 10) == nil)
        _ = pictures.write(pictureTakenAt: 0)
        let written = pictures.closingTime(end: 10)
        let closing = try #require(written)
        #expect(closing > 9.9 && closing < 10)
        #expect(pictures.closingTime(end: closing) == nil)
    }

    @Test("a display that gives nothing for ten seconds is given up on; a still one never is")
    func overdue() {
        var pictures = ScreenPictureTimeline()
        #expect(!pictures.isOverdue(now: 9))
        #expect(pictures.isOverdue(now: 11))
        _ = pictures.write(pictureTakenAt: 11)
        #expect(!pictures.isOverdue(now: 1_000))
    }
}

@Suite("Take timeline")
struct TakeTimelineTests {

    @Test("the take ends after everything written, on a whole audio frame")
    func endFrame() {
        #expect(TakeTimeline.endFrame(microphoneFrames: 96_000, pictureEnds: [1.9, 1.5], sampleRate: 48_000) == 96_000)
        #expect(TakeTimeline.endFrame(microphoneFrames: 96_000, pictureEnds: [2.5, 1.5], sampleRate: 48_000) == 120_000)
        #expect(TakeTimeline.endFrame(microphoneFrames: 0, pictureEnds: [0.00001], sampleRate: 48_000) == 1)
    }
}

@Suite("Take markers")
struct TakeMarkersTests {

    @Test("keeps moments from time zero on, in time order")
    func adding() {
        var markers = TakeMarkers()
        #expect(markers.add(at: 5) == true)
        #expect(markers.add(at: 0) == true)
        #expect(markers.add(at: 2.5) == true)
        #expect(markers.add(at: -0.001) == false)
        #expect(markers.add(at: .nan) == false)
        #expect(markers.all.map(\.time) == [0, 2.5, 5])
    }

    @Test("a moment after the end of the files is not in the take")
    func end() {
        var markers = TakeMarkers()
        _ = markers.add(at: 4)
        _ = markers.add(at: 4.001)
        #expect(markers.within(duration: 4).map(\.time) == [4])
    }
}
