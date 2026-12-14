import Foundation

/// What the window says about the run, at a glance.
///
/// The main window's toolbar shows this in its centre, and the prompter
/// shows it in its status row, so the two always agree.
public enum TakeStatus: Equatable, Sendable {
    /// Nothing is running; a take or a rehearsal can start.
    case ready
    /// Whole seconds before the run of this mode goes live.
    case countingDown(TakeSession.Mode, remaining: Int)
    /// The prompter is running without recording.
    case rehearsing(isPaused: Bool)
    /// The prompter is running, and the camera has not yet given the take a picture.
    case startingRecording
    /// The camera is being recorded, for this long so far.
    case recording(elapsed: TimeInterval)
    /// Recording has stopped and the movie file is still closing.
    case saving
    /// The saved take's audio is going through the voice clean-up chain.
    case cleaningUpVoice

    /// The status in words.
    public var label: String {
        switch self {
        case .ready: "Ready"
        case .countingDown(let mode, let remaining):
            "\(mode == .recording ? "Recording" : "Rehearsing") in \(remaining)"
        case .rehearsing(let isPaused): isPaused ? "Rehearsing, paused" : "Rehearsing"
        case .startingRecording: "Starting…"
        case .recording(let elapsed): "Recording, \(ElapsedTime.format(elapsed))"
        case .saving: "Saving…"
        case .cleaningUpVoice: "Cleaning up voice…"
        }
    }
}

extension TakeSession {

    /// Whether a countdown, a run, or the end of a recording is under way,
    /// so Stop takes the place of Record.
    public var isRunning: Bool {
        !canBegin
    }

    public func status(at now: Date) -> TakeStatus {
        switch phase {
        case .hidden, .ready:
            .ready
        case .countingDown(let mode, _):
            .countingDown(mode, remaining: countdownRemaining(at: now) ?? 1)
        case .live(.rehearsal, _):
            .rehearsing(isPaused: !scroll.isPlaying)
        case .live(.recording, nil):
            .startingRecording
        case .live(.recording, let start?):
            .recording(elapsed: max(0, now.timeIntervalSince(start)))
        case .finishing:
            .saving
        case .cleaningUpVoice:
            .cleaningUpVoice
        }
    }
}
