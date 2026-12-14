import Foundation
import Testing
@testable import NotchPrompterKit

private let start = Date(timeIntervalSinceReferenceDate: 5_000)

private func at(_ seconds: TimeInterval) -> Date {
    start.addingTimeInterval(seconds)
}

/// Four one-second lines at 60 wpm, with a three-second countdown.
private func makeSession(countdown: TimeInterval = 3) -> TakeSession {
    TakeSession(layout: layout([.speech("a b"), .speech("c d")], width: 10), wordsPerMinute: 60, countdown: countdown)
}

@Suite("Record or stop from any app")
struct GlobalRecordTests {

    @Test("with the prompter hidden or ready, it starts a take as Record does")
    func starts() {
        var session = makeSession()
        #expect(session.perform(.record, canRecord: true, at: at(0)) == [.showPrompter, .scheduleCountdownEnd(at(3))])
        #expect(session.phase == .countingDown(.recording, endsAt: at(3)))

        session = makeSession()
        _ = session.togglePrompter(at: at(0))
        #expect(session.perform(.record, canRecord: true, at: at(0)) == [.scheduleCountdownEnd(at(3))])
    }

    @Test("when a take cannot start, it gives a signal and changes nothing")
    func cannotStart() {
        var session = makeSession()
        #expect(session.perform(.record, canRecord: false, at: at(0)) == [.signalCannotRecord])
        #expect(session == makeSession())
        _ = session.togglePrompter(at: at(0))
        #expect(session.perform(.record, canRecord: false, at: at(0)) == [.signalCannotRecord])
        #expect(session.phase == .ready)
    }

    @Test("during the countdown to a take, it cancels, and nothing is recorded")
    func cancelsCountdown() {
        var session = makeSession()
        _ = session.begin(.recording, at: at(0))
        #expect(session.perform(.record, canRecord: false, at: at(1)) == [])
        #expect(session.phase == .ready)
        #expect(session.countdownDidEnd(scheduledFor: at(3), at: at(3)) == [])
    }

    @Test("while a take records, it stops it, and the take is not shown in Finder")
    func stops() {
        var session = makeSession(countdown: 0)
        _ = session.begin(.recording, at: at(0))
        session.recordingDidStart(at: at(0))
        #expect(session.perform(.record, canRecord: false, at: at(5)) == [.stopRecording(revealsTake: false)])
        #expect(session.phase == .finishing)
    }

    @Test("a rehearsal, its countdown, saving, and a voice clean-up go on undisturbed")
    func leavesTheRestAlone() {
        func expectUndisturbed(_ session: TakeSession, sourceLocation: SourceLocation = #_sourceLocation) {
            var after = session
            #expect(after.perform(.record, canRecord: true, at: at(9)) == [], sourceLocation: sourceLocation)
            #expect(after == session, sourceLocation: sourceLocation)
        }
        var session = makeSession()
        _ = session.begin(.rehearsal, at: at(0))
        expectUndisturbed(session)
        _ = session.countdownDidEnd(scheduledFor: at(3), at: at(3))
        expectUndisturbed(session)

        session = makeSession(countdown: 0)
        _ = session.begin(.recording, at: at(0))
        _ = session.stop(at: at(5))
        expectUndisturbed(session)
        session.voiceCleanUpDidStart()
        expectUndisturbed(session)
    }
}

@Suite("Hiding the prompter during a run")
struct HiddenScriptTests {

    /// A recorded take that went live at second 3.
    private func recording() -> TakeSession {
        var session = makeSession()
        _ = session.begin(.recording, at: at(0))
        _ = session.countdownDidEnd(scheduledFor: at(3), at: at(3))
        session.recordingDidStart(at: at(3))
        return session
    }

    @Test("a take goes on recording while the script is hidden, and the status stays on the screen")
    func keepsRecording() {
        var session = recording()
        #expect(session.togglePrompter(at: at(4)) == [.hideScript])
        #expect(!session.isScriptShown)
        #expect(session.isPrompterVisible)
        #expect(session.status(at: at(10)) == .recording(elapsed: 7))
        #expect(session.togglePrompter(at: at(10)) == [.showPrompter])
        #expect(session.isScriptShown)
        #expect(session.status(at: at(11)) == .recording(elapsed: 8))
    }

    @Test("hiding holds the reader's place, and showing goes on from there")
    func keepsPlace() {
        var session = recording()
        _ = session.togglePrompter(at: at(4))
        #expect(session.position(at: at(60)) == 1)
        _ = session.togglePrompter(at: at(60))
        #expect(session.position(at: at(61)) == 2)
    }

    @Test("a scroll that the reader paused stays paused when the script shows again")
    func staysPaused() {
        var session = recording()
        _ = session.togglePlayback(at: at(4))
        _ = session.togglePrompter(at: at(5))
        _ = session.togglePrompter(at: at(6))
        #expect(!session.scroll.isPlaying)
        #expect(session.position(at: at(9)) == 1)
    }

    @Test("pause and resume while hidden take effect when the script shows; the hidden script never moves")
    func pauseWhileHidden() {
        var session = recording()
        _ = session.togglePrompter(at: at(4))
        _ = session.togglePlayback(at: at(5))
        #expect(session.position(at: at(8)) == 1)
        _ = session.togglePrompter(at: at(8))
        #expect(!session.scroll.isPlaying)

        _ = session.togglePrompter(at: at(9))
        _ = session.togglePlayback(at: at(9))
        #expect(session.position(at: at(12)) == 1)
        _ = session.togglePrompter(at: at(12))
        #expect(session.position(at: at(13)) == 2)
    }

    @Test("a countdown goes on while hidden, and the scroll waits for the script to show")
    func countdown() {
        var session = makeSession()
        _ = session.begin(.recording, at: at(0))
        #expect(session.togglePrompter(at: at(1)) == [.hideScript])
        #expect(session.status(at: at(1)) == .countingDown(.recording, remaining: 2))
        #expect(session.countdownDidEnd(scheduledFor: at(3), at: at(3)) == [.startRecording])
        #expect(session.position(at: at(8)) == 0)
        _ = session.togglePrompter(at: at(8))
        #expect(session.position(at: at(9)) == 1)
    }

    @Test("hidden and shown again within the countdown, the scroll waits for its end as always")
    func shownWithinCountdown() {
        var session = makeSession()
        _ = session.begin(.recording, at: at(0))
        _ = session.togglePrompter(at: at(1))
        #expect(session.togglePrompter(at: at(2)) == [.showPrompter])
        #expect(!session.scroll.isPlaying)
        _ = session.countdownDidEnd(scheduledFor: at(3), at: at(3))
        #expect(session.position(at: at(4)) == 1)
    }

    @Test("once a take that was hidden is saved, the prompter stays hidden, and the next take shows it")
    func afterTheTake() {
        var session = recording()
        _ = session.togglePrompter(at: at(4))
        #expect(session.perform(.record, canRecord: true, at: at(5)) == [.stopRecording(revealsTake: false)])
        #expect(session.isPrompterVisible)
        #expect(session.status(at: at(5)) == .saving)
        #expect(session.recordingDidEnd(at: at(6)) == [.hidePrompter])
        #expect(session.phase == .hidden)
        #expect(session.begin(.recording, at: at(7)) == [.showPrompter, .scheduleCountdownEnd(at(10))])
        #expect(session.isScriptShown)
    }

    @Test("showing the script while the take is saved does not start the scroll")
    func shownWhileSaving() {
        var session = recording()
        _ = session.togglePrompter(at: at(4))
        _ = session.stop(at: at(5))
        #expect(session.togglePrompter(at: at(5)) == [.showPrompter])
        #expect(!session.scroll.isPlaying)
        #expect(session.recordingDidEnd(at: at(6)) == [])
        #expect(session.phase == .ready)
    }

    @Test("cancelling a hidden countdown or rehearsal leaves the prompter hidden")
    func cancelled() {
        var session = makeSession()
        _ = session.begin(.recording, at: at(0))
        _ = session.togglePrompter(at: at(1))
        #expect(session.stop(at: at(2)) == [.hidePrompter])
        #expect(session.phase == .hidden)

        _ = session.begin(.rehearsal, at: at(3))
        _ = session.countdownDidEnd(scheduledFor: at(6), at: at(6))
        _ = session.togglePrompter(at: at(7))
        #expect(session.stop(at: at(8)) == [.hidePrompter])
    }

    @Test("the shortcut from any app shows and hides it just as the toggle does")
    func shortcut() {
        var session = recording()
        var toggled = session
        #expect(session.perform(.togglePrompter, canRecord: false, at: at(4)) == toggled.togglePrompter(at: at(4)))
        #expect(session == toggled)
    }
}

@Suite("Shortcuts from any app, by phase")
struct GlobalCommandPhaseTests {

    @Test("the scroll's shortcuts work only during a run; record, and show or hide, always do")
    func available() {
        let always: Set<GlobalCommand> = [.record, .togglePrompter]
        var session = makeSession()
        #expect(session.availableGlobalCommands == always)
        _ = session.begin(.rehearsal, at: at(0))
        #expect(session.availableGlobalCommands == always)
        _ = session.countdownDidEnd(scheduledFor: at(3), at: at(3))
        #expect(session.availableGlobalCommands == always.union([.toggleScroll, .nextParagraph]))
        _ = session.stop(at: at(4))
        #expect(session.availableGlobalCommands == always)

        session = makeSession(countdown: 0)
        _ = session.begin(.recording, at: at(0))
        #expect(session.availableGlobalCommands.isSuperset(of: [.toggleScroll, .nextParagraph]))
        _ = session.togglePrompter(at: at(1))
        #expect(session.availableGlobalCommands.isSuperset(of: [.toggleScroll, .nextParagraph]))
        _ = session.stop(at: at(1))
        #expect(session.availableGlobalCommands == always)
        session.voiceCleanUpDidStart()
        #expect(session.availableGlobalCommands == always)
    }

    @Test("a marker can be dropped only from the first picture until Stop, and never in a rehearsal")
    func markerPhases() {
        var session = makeSession(countdown: 0)
        _ = session.begin(.rehearsal, at: at(0))
        #expect(session.perform(.marker, canRecord: true, at: at(1)) == [])
        _ = session.stop(at: at(1))

        _ = session.begin(.recording, at: at(2))
        #expect(!session.availableGlobalCommands.contains(.marker))
        #expect(session.perform(.marker, canRecord: true, at: at(2)) == [])
        session.recordingDidStart(at: at(2))
        #expect(session.availableGlobalCommands == Set(GlobalCommand.allCases))
        #expect(session.perform(.marker, canRecord: false, at: at(3)) == [.addMarker])
        _ = session.togglePrompter(at: at(3))
        #expect(session.perform(.marker, canRecord: false, at: at(3)) == [.addMarker])
        _ = session.stop(at: at(4))
        #expect(!session.availableGlobalCommands.contains(.marker))
    }

    @Test("a marker is confirmed once the take has it: named at first, then only counted, and gone with the take")
    func markerNotice() {
        var session = makeSession(countdown: 0)
        _ = session.begin(.recording, at: at(0))
        session.recordingDidStart(at: at(0))
        _ = session.perform(.marker, canRecord: false, at: at(1))
        #expect(session.markerNotice(at: at(1)) == nil)
        session.recordingDidAddMarker(count: 1, at: at(1))
        #expect(session.markerNotice(at: at(1.5)) == MarkerNotice(count: 1, isNew: true))
        #expect(session.markerNotice(at: at(9)) == MarkerNotice(count: 1, isNew: false))
        _ = session.stop(at: at(10))
        #expect(session.markerNotice(at: at(10)) == nil)
        _ = session.recordingDidEnd(at: at(11))

        _ = session.begin(.recording, at: at(12))
        session.recordingDidStart(at: at(12))
        #expect(session.markerNotice(at: at(12)) == nil)
    }

    @Test("pausing the scroll leaves the take recording, and never starts a rehearsal")
    func toggleScroll() {
        var session = makeSession()
        _ = session.togglePrompter(at: at(0))
        #expect(session.perform(.toggleScroll, canRecord: true, at: at(0)) == [])
        #expect(session.phase == .ready)

        _ = session.begin(.recording, at: at(0))
        _ = session.perform(.toggleScroll, canRecord: true, at: at(1))
        _ = session.countdownDidEnd(scheduledFor: at(3), at: at(3))
        session.recordingDidStart(at: at(3))
        #expect(session.position(at: at(4)) == 1)
        #expect(session.perform(.toggleScroll, canRecord: false, at: at(4)) == [])
        #expect(session.position(at: at(6)) == 1)
        #expect(session.status(at: at(6)) == .recording(elapsed: 3))
        _ = session.perform(.toggleScroll, canRecord: false, at: at(6))
        #expect(session.position(at: at(7)) == 2)
    }

    @Test("next paragraph moves on during a run, also while the script is hidden, and at no other time")
    func nextParagraph() {
        var session = makeSession(countdown: 0)
        _ = session.togglePrompter(at: at(0))
        _ = session.perform(.nextParagraph, canRecord: true, at: at(0))
        #expect(session.position(at: at(0)) == 0)
        _ = session.begin(.rehearsal, at: at(0))
        _ = session.togglePrompter(at: at(0.5))
        #expect(session.perform(.nextParagraph, canRecord: true, at: at(0.5)) == [])
        #expect(session.position(at: at(0.5)) == 2)
    }
}
