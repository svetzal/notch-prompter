import NotchPrompterKit
import SwiftUI

/// The shortcuts that work from any app. Each one can be changed, turned
/// off, and put back to its default. What is wrong with one shows under it.
struct GlobalShortcutSection: View {

    let shortcuts: GlobalShortcutModel

    var body: some View {
        Section {
            ForEach(GlobalCommand.allCases, id: \.self) { command in
                GlobalShortcutRow(shortcuts: shortcuts, command: command)
            }
        } header: {
            Text("Shortcuts from any app")
        }
        .onDisappear { shortcuts.cancelCapture() }
    }
}

private struct GlobalShortcutRow: View {

    let shortcuts: GlobalShortcutModel
    let command: GlobalCommand

    private var setting: GlobalShortcuts.Setting { shortcuts.settings[command] }
    private var isCapturing: Bool { shortcuts.capturing == command }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            LabeledContent(command.summary) {
                HStack(spacing: 8) {
                    if setting.shortcut != command.defaultShortcut, !isCapturing {
                        Button {
                            shortcuts.restoreDefault(of: command)
                        } label: {
                            Label("Restore Default", systemImage: "arrow.counterclockwise")
                        }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .help("Restore the default, \(shortcuts.label(of: command.defaultShortcut))")
                    }
                    shortcutButton
                    Toggle("On", isOn: isOn)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                        .accessibilityLabel("\(command.summary) shortcut")
                }
            }
            if let note {
                Label(note, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var shortcutButton: some View {
        Button {
            if isCapturing {
                shortcuts.cancelCapture()
            } else {
                shortcuts.startCapture(for: command)
            }
        } label: {
            Text(buttonTitle).frame(minWidth: 84)
        }
        .disabled(!setting.isOn)
        .help(isCapturing ? "Type the new shortcut, or press Esc to keep the old one" : "Change the shortcut")
        .accessibilityLabel(isCapturing ? "Type the new shortcut for \(command.summary)" : "Change \(buttonTitle)")
    }

    private var buttonTitle: String {
        guard isCapturing else { return shortcuts.label(for: command) }
        return shortcuts.capture.typed.map(shortcuts.label(of:)) ?? "Type keys…"
    }

    private var note: String? {
        if isCapturing {
            return shortcuts.capture.needsModifier ? "Hold ⌃, ⌥, or ⌘ with the key." : nil
        }
        return shortcuts.problem(with: command)
    }

    private var isOn: Binding<Bool> {
        Binding(get: { setting.isOn }, set: { shortcuts.turn(command, on: $0) })
    }
}
