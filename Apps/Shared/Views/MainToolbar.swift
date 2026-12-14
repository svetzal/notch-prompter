import NotchPrompterKit
import SwiftUI

/// The main window's toolbar: the prompter and the take, run from one place.
///
/// Leading: show or hide the prompter, and rehearse. Centre: the take's
/// status. Trailing: speed, prompter settings, the system Video Effects
/// panel, and Record, which becomes Stop while a run is under way. People
/// can rearrange it with Customize Toolbar, and add the optional Microphone
/// Modes button there.
struct MainToolbar: CustomizableToolbarContent {

    let model: AppModel

    var body: some CustomizableToolbarContent {
        ToolbarItem(id: "prompter", placement: .navigation) {
            PrompterToggle(prompter: model.prompter, shortcuts: model.shortcuts)
        }
        ToolbarItem(id: "rehearse", placement: .navigation) {
            RehearseButton(prompter: model.prompter)
        }
        ToolbarItem(id: "status", placement: .principal) {
            TakeStatusView(prompter: model.prompter, capture: model.capture)
        }
        ToolbarItem(id: "speed", placement: .primaryAction) {
            SpeedControl(prompter: model.prompter)
        }
        ToolbarItem(id: "settings", placement: .primaryAction) {
            PrompterSettingsButton(prompter: model.prompter, shortcuts: model.shortcuts)
        }
        ToolbarItem(id: "videoEffects", placement: .primaryAction) {
            Button {
                model.capture.showVideoEffectsPanel()
            } label: {
                Label("Video Effects", systemImage: "camera.filters")
            }
            .help("Open the system Video Effects panel: Portrait, Studio Light, Background, and Edge Light")
        }
        // Optional: off by default, so the toolbar stays uncrowded. People
        // can add it with Customize Toolbar.
        ToolbarItem(id: "microphoneModes", placement: .primaryAction, showsByDefault: false) {
            Button {
                model.capture.showMicrophoneModesPanel()
            } label: {
                Label("Mic Modes", systemImage: "waveform.and.mic")
            }
            .help("Open the system Microphone Modes panel: Standard, Voice Isolation, and Wide Spectrum")
        }
        ToolbarItem(id: "record", placement: .primaryAction) {
            RecordButton(model: model)
        }
    }
}

private struct PrompterToggle: View {

    let prompter: PrompterController
    let shortcuts: GlobalShortcutModel

    var body: some View {
        Toggle(isOn: isShown) {
            Label("Prompter", systemImage: "rectangle.topthird.inset.filled")
        }
        .help(
            "\(prompter.session.isScriptShown ? "Hide" : "Show") the prompter (\(Shortcuts.togglePrompter.label)"
                + "\(shortcuts.hint(for: .togglePrompter)))"
        )
    }

    private var isShown: Binding<Bool> {
        Binding(
            get: { prompter.session.isScriptShown },
            set: { if $0 != prompter.session.isScriptShown { prompter.togglePrompter() } }
        )
    }
}

private struct RehearseButton: View {

    let prompter: PrompterController

    var body: some View {
        Button {
            prompter.rehearse()
        } label: {
            Label("Rehearse", systemImage: "play")
        }
        .disabled(!prompter.session.canBegin)
        .help(
            "Run the prompter without recording (\(Shortcuts.rehearse.label), "
                + "or \(PrompterKeyCommand.togglePlayback.keyLabel) while the prompter shows)"
        )
    }
}

/// Ready, the countdown, a rehearsal, starting, the recording's elapsed time, saving,
/// or the voice clean-up.
private struct TakeStatusView: View {

    let prompter: PrompterController
    let capture: CaptureModel

    var body: some View {
        TimelineView(.animation(minimumInterval: 0.25, paused: !prompter.session.isRunning)) { context in
            content(for: prompter.session.status(at: context.date))
                .font(.headline.monospacedDigit())
                .frame(minWidth: 110)
        }
    }

    @ViewBuilder
    private func content(for status: TakeStatus) -> some View {
        switch status {
        case .ready, .startingRecording, .saving, .cleaningUpVoice:
            Text(status.label).foregroundStyle(.secondary)
        case .countingDown, .rehearsing:
            Text(status.label)
        case .recording(let elapsed):
            // The format cannot change during a take, so the current one is the take's.
            let isVertical = capture.videoFormat == .vertical
            HStack(spacing: 6) {
                Circle().fill(.red).frame(width: 9, height: 9)
                Text(ElapsedTime.format(elapsed))
                if isVertical {
                    Text("Vertical").foregroundStyle(.secondary)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Recording\(isVertical ? " vertical" : ""), \(ElapsedTime.format(elapsed))")
        }
    }
}

/// Slower, the speed, and faster: adjusted while reading, so it stays in reach.
private struct SpeedControl: View {

    let prompter: PrompterController

    var body: some View {
        let speed = prompter.settings.wordsPerMinute
        ControlGroup {
            Button {
                prompter.settings.slower()
            } label: {
                Label("Slower", systemImage: "minus")
            }
            .disabled(speed <= PrompterSettings.speedRange.lowerBound)
            .help(help(for: .slower))
            Text("\(Int(speed)) wpm")
                .monospacedDigit()
                .frame(minWidth: 64)
            Button {
                prompter.settings.faster()
            } label: {
                Label("Faster", systemImage: "plus")
            }
            .disabled(speed >= PrompterSettings.speedRange.upperBound)
            .help(help(for: .faster))
        } label: {
            Label("Speed", systemImage: "gauge.with.dots.needle.50percent")
        }
    }

    private func help(for command: PrompterKeyCommand) -> String {
        "\(command.summary) by \(Int(PrompterSettings.speedStep)) wpm (\(command.keyLabel) while the prompter shows)"
    }
}

private struct PrompterSettingsButton: View {

    let prompter: PrompterController
    let shortcuts: GlobalShortcutModel
    @State private var isPresented = false

    var body: some View {
        Button {
            isPresented.toggle()
        } label: {
            Label("Prompter Settings", systemImage: "slider.horizontal.3")
        }
        .help("Prompter settings: text size, lines, width, countdown, display, keys, and shortcuts from any app")
        .popover(isPresented: $isPresented, arrowEdge: .bottom) {
            PrompterSettingsForm(prompter: prompter, shortcuts: shortcuts)
        }
    }
}

/// Record, or Stop while a countdown, a run, saving, or a voice clean-up is under way.
private struct RecordButton: View {

    let model: AppModel

    var body: some View {
        let session = model.prompter.session
        Group {
            if session.isRunning {
                Button {
                    model.prompter.stop()
                } label: {
                    Label("Stop", systemImage: "stop.fill")
                }
                .disabled(session.isFinishingTake)
                .help(
                    "Stop (\(PrompterKeyCommand.stop.keyLabel) or \(Shortcuts.stop.label)"
                        + "\(model.shortcuts.hint(for: .record)))"
                )
            } else {
                Button {
                    model.prompter.record()
                } label: {
                    Label("Record", systemImage: "record.circle")
                }
                .disabled(!model.canRecord)
                .help(recordHelp)
            }
        }
        .labelStyle(.titleAndIcon)
        .buttonStyle(.borderedProminent)
        .tint(.red)
    }

    private var recordHelp: String {
        if !model.capture.access.canUseCamera {
            return "Record needs camera access"
        }
        if model.voice.isCleaningUp {
            return "Record waits until the voice clean-up is done"
        }
        return "Count down, then record a take with the prompter (\(Shortcuts.record.label)\(model.shortcuts.hint(for: .record)))"
    }
}
