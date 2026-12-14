import NotchPrompterKit
import SwiftUI

/// The display to record with each take, with its permission notice.
struct ScreenSection: View {

    let capture: CaptureModel
    /// A recorded take is under way, so the choice holds still.
    let isTakeInProgress: Bool

    private var screen: ScreenModel { capture.screen }

    var body: some View {
        Section {
            if let notice = screen.source.notice {
                AccessNoticeView(notice: notice) { capture.openPrivacySettings(for: notice.medium) }
            }
            Picker("Screen", selection: selection) {
                Text("Off").tag(String?.none)
                ForEach(screen.displays) { display in
                    Text(display.name).tag(Optional(display.uuid))
                }
                if let choice = screen.choice, case .notConnected = screen.source {
                    Text("\(choice.name) (not connected)").tag(Optional(choice.id))
                }
            }
            .disabled(isTakeInProgress || capture.isConfigurationLocked)
            .help("Record a display, and the Mac's sound, in a movie beside the camera's")
        } header: {
            Text("Screen Recording")
        } footer: {
            Text("With a display chosen, a take is a folder: camera.mov, screen.mov, and take.json. "
                + "Both movies start and end together. The prompter is left out of the picture.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var selection: Binding<String?> {
        Binding(get: { screen.choice?.id }, set: { screen.choose($0) })
    }
}
