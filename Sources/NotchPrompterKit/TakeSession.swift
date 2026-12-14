import Foundation

/// The prompter and recording lifecycle, as a pure state machine.
///
/// The app feeds it events (a key press, the countdown ending, the movie
/// file closing) with the current time, and gets back ``Command``s to carry
/// out: show or hide the panel, start or stop recording, schedule the end of
/// the countdown. Nothing here touches a window or a camera, so every rule
/// about what happens when is testable.
///
/// The phases run:
///
/// ```
/// hidden ──show──▶ ready ──begin──▶ countingDown ──▶ live ──stop──▶ ready ──stop──▶ hidden
///                                                     │ (recording)
///                                                     └──stop──▶ finishing ──file closed──▶ ready
///                                                                    │
///                                                                    └──voice clean-up──▶ cleaningUpVoice ──done──▶ ready
/// ```
public struct TakeSession: Equatable, Sendable {

    public enum Mode: Equatable, Sendable {
        /// Prompter only: practice without recording.
        case rehearsal
        /// Prompter and recording together.
        case recording
    }

    public enum Phase: Equatable, Sendable {
        case hidden
        case ready
        case countingDown(Mode, endsAt: Date)
        /// The prompter is running. `recordingSince` is when the camera's
        /// first picture was written: `nil` in a rehearsal, and in a take
        /// until that picture arrives.
        case live(Mode, recordingSince: Date?)
        /// Recording has been told to stop; the movie file is still closing.
        case finishing
        /// The movie is saved, and its audio is going through the voice
        /// clean-up chain. The next take waits until it is done.
        case cleaningUpVoice
    }

    public enum Command: Equatable, Sendable {
        case showPrompter
        case hidePrompter
        /// Call ``TakeSession/countdownDidEnd(scheduledFor:at:)`` at this moment.
        case scheduleCountdownEnd(Date)
        case startRecording
        /// `revealsTake` is whether the saved take is shown in Finder, which brings Finder forward.
        case stopRecording(revealsTake: Bool)
        /// Say, without a window, that a take cannot start now.
        case signalCannotRecord
    }

    public private(set) var phase: Phase = .hidden
    public private(set) var scroll: ScrollRun
    /// Seconds of countdown before each run.
    public var countdown: TimeInterval

    public init(layout: PrompterLayout, wordsPerMinute: Double, countdown: TimeInterval) {
        scroll = ScrollRun(layout: layout, wordsPerMinute: wordsPerMinute)
        self.countdown = countdown
    }

    // MARK: - Reading the state

    public var isPrompterVisible: Bool {
        phase != .hidden
    }

    /// Whether a recorded take is counting down, recording, or closing its
    /// file. Settings that shape the movie, such as its format, hold still
    /// until it ends. A rehearsal records nothing, so it does not count.
    public var isTakeInProgress: Bool {
        switch phase {
        case .countingDown(.recording, _), .live(.recording, _), .finishing: true
        default: false
        }
    }

    /// Whether a recorded take is saving or being cleaned up: Stop has
    /// nothing left to stop, and the next take waits.
    public var isFinishingTake: Bool {
        phase == .finishing || phase == .cleaningUpVoice
    }

    /// Whether a take can start now.
    public var canBegin: Bool {
        phase == .hidden || phase == .ready
    }

    /// Whole seconds left in the countdown, never showing zero.
    public func countdownRemaining(at now: Date) -> Int? {
        guard case .countingDown(_, let endsAt) = phase else { return nil }
        return max(1, Int(endsAt.timeIntervalSince(now).rounded(.up)))
    }

    public func position(at now: Date) -> Double {
        scroll.position(at: now)
    }

    // MARK: - Lifecycle events

    public mutating func showPrompter() -> [Command] {
        guard phase == .hidden else { return [] }
        phase = .ready
        return [.showPrompter]
    }

    /// Starts a rehearsal or a recorded take: the countdown, then the scroll.
    ///
    /// A run that would start at the end of the script starts from the top.
    public mutating func begin(_ mode: Mode, at now: Date) -> [Command] {
        guard canBegin else { return [] }
        var commands: [Command] = phase == .hidden ? [.showPrompter] : []
        scroll.pause(at: now)
        if scroll.isFinished(at: now) {
            scroll.seek(to: 0, at: now)
        }
        let endsAt = now.addingTimeInterval(max(0, countdown))
        phase = .countingDown(mode, endsAt: endsAt)
        if countdown > 0 {
            commands.append(.scheduleCountdownEnd(endsAt))
        } else {
            commands += countdownDidEnd(scheduledFor: endsAt, at: now)
        }
        return commands
    }

    /// The countdown scheduled for `endsAt` has run out.
    ///
    /// A stale timer, from a countdown that was cancelled and replaced, does
    /// nothing because its `endsAt` no longer matches.
    public mutating func countdownDidEnd(scheduledFor endsAt: Date, at now: Date) -> [Command] {
        guard case .countingDown(let mode, let expected) = phase, expected == endsAt else { return [] }
        phase = .live(mode, recordingSince: nil)
        scroll.play(at: now)
        return mode == .recording ? [.startRecording] : []
    }

    /// The camera's first picture is in the movie, taken at `start`.
    /// Until then the take is only starting, and nothing may say it records.
    public mutating func recordingDidStart(at start: Date) {
        if case .live(.recording, nil) = phase {
            phase = .live(.recording, recordingSince: start)
        }
    }

    /// A shortcut pressed in any app, perhaps while this one is out of sight.
    ///
    /// `canRecord` is whether the camera, the display, and the voice
    /// clean-up allow a take. It matters only when one would start.
    public mutating func perform(_ command: GlobalCommand, canRecord: Bool, at now: Date) -> [Command] {
        switch command {
        case .record: toggleRecording(canRecord: canRecord, at: now)
        }
    }

    /// Starts a take, cancels its countdown, or stops it. A rehearsal, and a
    /// take that is being saved, go on undisturbed.
    ///
    /// The person is in another app, so the take is not shown in Finder.
    private mutating func toggleRecording(canRecord: Bool, at now: Date) -> [Command] {
        switch phase {
        case .hidden, .ready:
            canRecord ? begin(.recording, at: now) : [.signalCannotRecord]
        case .countingDown(.recording, _), .live(.recording, _):
            stop(at: now, revealsTake: false)
        case .countingDown(.rehearsal, _), .live(.rehearsal, _), .finishing, .cleaningUpVoice:
            []
        }
    }

    /// Esc: stop whatever is running, or hide the prompter if nothing is.
    public mutating func stop(at now: Date) -> [Command] {
        stop(at: now, revealsTake: true)
    }

    private mutating func stop(at now: Date, revealsTake: Bool) -> [Command] {
        switch phase {
        case .hidden, .finishing, .cleaningUpVoice:
            return []
        case .ready:
            phase = .hidden
            return [.hidePrompter]
        case .countingDown:
            phase = .ready
            return []
        case .live(.rehearsal, _):
            scroll.pause(at: now)
            phase = .ready
            return []
        case .live(.recording, _):
            scroll.pause(at: now)
            phase = .finishing
            return [.stopRecording(revealsTake: revealsTake)]
        }
    }

    /// The saved take's audio is going through the voice clean-up chain.
    /// Only a take that is saving moves on to its clean-up.
    public mutating func voiceCleanUpDidStart() {
        if phase == .finishing {
            phase = .cleaningUpVoice
        }
    }

    /// The take is over: its movie file has closed (because we stopped it,
    /// or because recording failed on its own, such as a full disk or an
    /// unplugged camera) and any voice clean-up is done.
    public mutating func recordingDidEnd(at now: Date) {
        switch phase {
        case .finishing, .cleaningUpVoice, .live(.recording, _):
            scroll.pause(at: now)
            phase = .ready
        default:
            break
        }
    }

    // MARK: - Scroll controls

    /// Space: start a rehearsal from ready, or pause and resume a live run.
    public mutating func togglePlayback(at now: Date) -> [Command] {
        switch phase {
        case .ready:
            return begin(.rehearsal, at: now)
        case .live:
            scroll.togglePlayback(at: now)
            return []
        default:
            return []
        }
    }

    public mutating func setSpeed(_ wordsPerMinute: Double, at now: Date) {
        scroll.setSpeed(wordsPerMinute, at: now)
    }

    public mutating func nudge(byLines lines: Double, at now: Date) {
        scroll.nudge(byLines: lines, at: now)
    }

    public mutating func jumpToPreviousParagraph(at now: Date) {
        scroll.jumpToPreviousBlock(at: now)
    }

    public mutating func jumpToNextParagraph(at now: Date) {
        scroll.jumpToNextBlock(at: now)
    }

    public mutating func rewindToStart(at now: Date) {
        scroll.seek(to: 0, at: now)
    }

    /// Takes a new layout (new text, font size, or width) without losing the place.
    public mutating func relayout(_ layout: PrompterLayout, at now: Date) {
        scroll.relayout(layout, at: now)
    }
}
