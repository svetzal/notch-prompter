import Foundation
import Observation

/// The composition root: one instance per app run, owning every model.
@MainActor
@Observable
final class AppModel {

    let library: ScriptLibrary
    let prompter: PrompterController
    let capture: CaptureModel
    let voice: VoiceModel
    let shortcuts: GlobalShortcutModel

    init(
        library: ScriptLibrary = ScriptLibrary(),
        prompter: PrompterController = PrompterController(),
        capture: CaptureModel = CaptureModel(),
        voice: VoiceModel = VoiceModel(),
        shortcuts: GlobalShortcutModel = GlobalShortcutModel()
    ) {
        self.library = library
        self.prompter = prompter
        self.capture = capture
        self.voice = voice
        self.shortcuts = shortcuts
        prompter.setDocument(library.document)
        prompter.script = library.selectedForTake
        library.onChange = { [weak prompter, weak library] in
            guard let prompter, let library else { return }
            let switchedScript = prompter.script != library.selectedForTake
            prompter.setDocument(library.document)
            prompter.script = library.selectedForTake
            if switchedScript {
                prompter.rewindIfIdle()
            }
        }
        prompter.recorder = capture
        capture.onRecordingStarted = { [weak prompter] in prompter?.recordingDidStart(at: $0) }
        capture.onMarkerAdded = { [weak prompter] in prompter?.recordingDidAddMarker(count: $0) }
        capture.onRecordingEnded = { [weak prompter] in prompter?.recordingDidEnd() }
        capture.prompterWindowID = { [weak prompter] in prompter?.panelWindowID }
        capture.finishTake = { [weak self] take in await self?.cleanUpVoice(of: take) }
        prompter.isTypingShortcut = { [weak shortcuts] in shortcuts?.capturing != nil }
        prompter.onAvailableCommandsChange = { [weak shortcuts] in shortcuts?.available = $0 }
        shortcuts.start(available: prompter.session.availableGlobalCommands) { [weak self] command, press in
            guard let self else { return }
            self.prompter.perform(command, pressedAt: press, canRecord: canRecord)
        }
        voice.recoverInterruptedCleanUps(in: RecordingFolder.url)
        Task { await capture.start() }
    }

    /// Whether a recorded take can start now: nothing running, no voice
    /// clean-up under way, the camera allowed, and the chosen display ready.
    var canRecord: Bool {
        prompter.session.canBegin && !voice.isCleaningUp && capture.access.canUseCamera
            && capture.screen.source.allowsRecording
    }

    /// The first error any model is holding, for the window's alert.
    var errorMessage: String? {
        library.errorMessage ?? capture.errorMessage ?? voice.errorMessage
    }

    func clearErrors() {
        library.errorMessage = nil
        capture.errorMessage = nil
        voice.errorMessage = nil
    }

    /// A saved take goes through the voice chain when the chain is on.
    private func cleanUpVoice(of take: RecordedTake) async {
        guard voice.chain.cleansTakes else { return }
        prompter.voiceCleanUpDidStart()
        await voice.cleanUp(take: take)
    }
}
