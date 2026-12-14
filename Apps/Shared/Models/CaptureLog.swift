import NotchPrompterKit
import os

/// What the capture model writes to the `recording` log category.
enum CaptureLog {

    static func formatSwitch(_ formatSwitch: CameraFormatSwitch) {
        let format = formatSwitch.videoFormat.rawValue
        guard formatSwitch.isRequestedFormat else {
            Logger.recording.notice("""
                Camera format did not hold for \(format, privacy: .public) takes: asked for \
                \(formatSwitch.requestedSize, privacy: .public), but after the configuration committed \
                the camera runs \(formatSwitch.size, privacy: .public)
                """)
            return
        }
        if formatSwitch.isNative {
            Logger.recording.notice("""
                Camera switched from \(formatSwitch.presetSize, privacy: .public) \
                to its native \(formatSwitch.size, privacy: .public) format for \(format, privacy: .public) takes
                """)
        } else {
            // The size here may still be the old format: the preset moves the
            // camera after the lock is released. The take-start line logs the
            // size each take actually used.
            Logger.recording.notice("""
                Camera has no native \(format, privacy: .public) format; the session preset chooses one \
                and each \(format, privacy: .public) take is cropped
                """)
        }
    }

    static func start(of crop: VideoCrop) {
        let format = crop.format.rawValue
        if !crop.needsCrop, crop.format == .vertical {
            Logger.recording.notice("vertical take: native \(crop.source, privacy: .public) format; no crop")
        } else if crop.needsCrop {
            Logger.recording.notice("""
                \(format, privacy: .public) take: camera \(crop.source, privacy: .public), \
                encoder asked for \(crop.output, privacy: .public) with aspect fill
                """)
        } else {
            Logger.recording.notice(
                "\(format, privacy: .public) take: camera \(crop.source, privacy: .public) already has the shape; no crop"
            )
        }
    }

    /// Edge Light changes how a take looks but leaves no mark in the file,
    /// so this log line is the only record of whether it was on. Below
    /// macOS 26.2 every value reads false.
    static func edgeLight(_ reading: EffectReading) {
        Logger.recording.notice("""
            Edge Light at take start: enabled \(reading.isEnabled, privacy: .public), \
            active \(reading.isActive, privacy: .public), \
            format supported \(reading.isSupported, privacy: .public)
            """)
    }

    /// Read at take start, not from the window's copy, so the log has the
    /// mode with the take's audio route in place. Whether the mode applies
    /// to a capture session's recording is still to be confirmed; logging
    /// both values lets a take's log answer that.
    static func microphoneMode(preferred: MicrophoneMode, active: MicrophoneMode) {
        Logger.recording.notice("""
            Microphone mode at take start: preferred \(preferred.displayName, privacy: .public), \
            active \(active.displayName, privacy: .public)
            """)
    }

    /// What was lost, for a take whose sync or smoothness is in doubt.
    static func end(of report: TakeRecording.Report) {
        if let camera = report.camera {
            Logger.recording.notice("""
                Take of \(report.duration, format: .fixed(precision: 3), privacy: .public) s: \
                camera \(camera.pixelSize, privacy: .public), \(camera.droppedFrames, privacy: .public) frames dropped, \
                \(camera.microphoneGaps.count, privacy: .public) microphone gaps \
                (\(camera.microphoneGaps.seconds, format: .fixed(precision: 3), privacy: .public) s)
                """)
        }
        if let screen = report.screen {
            Logger.recording.notice("""
                Screen of \(screen.duration, format: .fixed(precision: 3), privacy: .public) s: \
                \(screen.pixelSize, privacy: .public), \(screen.droppedFrames, privacy: .public) frames dropped, \
                \(screen.lateFrames, privacy: .public) late, first picture at \
                \(screen.firstPictureAt, format: .fixed(precision: 3), privacy: .public) s, \
                \(screen.systemAudioGaps.count, privacy: .public) system audio gaps \
                (\(screen.systemAudioGaps.seconds, format: .fixed(precision: 3), privacy: .public) s)
                """)
        }
        if let problem = report.screenProblem {
            Logger.recording.error("Screen recording problem: \(problem, privacy: .public)")
        }
        if let note = report.note ?? report.failure {
            Logger.recording.error("Take ended on its own: \(note, privacy: .public)")
        }
    }
}
