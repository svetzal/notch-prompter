import NotchPrompterKit
import SwiftUI

/// The prompter's look and placement, the shortcuts that work from any app,
/// and the keys reference, shown in the
/// toolbar's Prompter Settings popover. Speed lives in the toolbar itself.
struct PrompterSettingsForm: View {

    @Bindable var prompter: PrompterController
    let shortcuts: GlobalShortcutModel

    /// Two columns, because one would be taller than a MacBook's display.
    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            settingsForm.frame(width: 380)
            keysReference.frame(width: 300)
        }
        .formStyle(.grouped)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var settingsForm: some View {
        Form {
            Section("Prompter") {
                LabeledContent("Text size") {
                    Stepper(
                        "\(Int(prompter.settings.fontSize)) pt",
                        value: $prompter.settings.fontSize,
                        in: PrompterSettings.fontSizeRange,
                        step: PrompterSettings.fontSizeStep
                    )
                }
                LabeledContent("Lines") {
                    Stepper(
                        "\(prompter.settings.visibleLines)",
                        value: $prompter.settings.visibleLines,
                        in: PrompterSettings.visibleLinesRange
                    )
                }
                LabeledContent("Width") {
                    Slider(value: $prompter.settings.width, in: PrompterSettings.widthRange, step: 10)
                }
                LabeledContent("Countdown") {
                    Stepper(
                        "\(prompter.settings.countdownSeconds) s",
                        value: $prompter.settings.countdownSeconds,
                        in: PrompterSettings.countdownRange
                    )
                }
                Picker("Display", selection: displaySelection) {
                    ForEach(prompter.displays) { display in
                        Text(display.hasNotch ? "\(display.name) (notch)" : display.name)
                            .tag(Optional(display.id))
                    }
                }
            }
            GlobalShortcutSection(shortcuts: shortcuts)
        }
    }

    private var keysReference: some View {
        Form {
            Section("Keys while the prompter shows") {
                ForEach(PrompterKeyCommand.allCases, id: \.self) { command in
                    LabeledContent(command.summary) {
                        Text(command.keyLabel).monospaced()
                    }
                    .font(.caption)
                }
            }
        }
    }

    private var displaySelection: Binding<CGDirectDisplayID?> {
        Binding(
            get: { prompter.activeDisplay?.id },
            set: { prompter.preferredDisplayID = $0 }
        )
    }
}
