import AppKit
import AVFoundation
import NotchPrompterKit
import Observation
import os

/// The camera, the microphone, the display to record, their permissions, the
/// video effects, the microphone mode, and the video format.
@MainActor
@Observable
final class CaptureModel {

    private(set) var access = CaptureAccess(camera: .notDetermined, microphone: .notDetermined)
    private(set) var cameras: [CaptureDeviceInfo] = []
    private(set) var microphones: [CaptureDeviceInfo] = []
    private(set) var activeCameraID: String?
    private(set) var activeMicrophoneID: String?
    /// The take shape the session was last configured for.
    @ObservationIgnored private var activeVideoFormat: VideoFormat?
    private(set) var effects = EffectsPresentation(.noCamera)
    /// The system microphone mode, chosen and in use. Read-only to the app.
    private(set) var microphoneMode = MicrophoneModePresentation(preferred: .standard, active: .standard)
    /// The camera's current frame size, `nil` without a camera.
    private(set) var cameraSize: PixelSize?
    /// The last take that finished writing.
    private(set) var lastTake: RecordedTake?
    var errorMessage: String?

    /// Called when the camera's first picture is in the take's movie, with the time of that moment.
    @ObservationIgnored var onRecordingStarted: (@MainActor (Date) -> Void)?

    /// Called when the take has a new marker, with how many it has now.
    @ObservationIgnored var onMarkerAdded: (@MainActor (Int) -> Void)?

    /// Called when a take is over, whether it worked or not: its movie file
    /// has closed, and any work in ``finishTake`` is done.
    @ObservationIgnored var onRecordingEnded: (@MainActor () -> Void)?

    /// Runs on a saved take once it has its shape, before it is shown. The
    /// take stays finishing until this returns. The voice clean-up runs here.
    @ObservationIgnored var finishTake: (@MainActor (RecordedTake) async -> Void)?

    /// The prompter's window, which the screen recording leaves out.
    @ObservationIgnored var prompterWindowID: (@MainActor () -> CGWindowID?)?

    /// The camera chosen in the window, remembered while it is disconnected.
    var preferredCameraID: String? {
        didSet {
            defaults.set(preferredCameraID, forKey: Keys.camera)
            applySelection()
        }
    }

    var preferredMicrophoneID: String? {
        didSet {
            defaults.set(preferredMicrophoneID, forKey: Keys.microphone)
            applySelection()
        }
    }

    /// The shape the next take records in. Changing it switches the camera
    /// to a native format for that shape, when it has one, right away rather
    /// than at Record, so the preview shows what the take will record.
    var videoFormat: VideoFormat {
        didSet {
            defaults.set(videoFormat.rawValue, forKey: Keys.videoFormat)
            applySelection()
        }
    }

    /// The part of the camera's frame the next take keeps, for the preview.
    var previewCrop: VideoCrop? {
        cameraSize.map { VideoCrop(source: $0, format: videoFormat) }
    }

    /// While a take records, inputs must not change. Changes wait until this clears.
    var isConfigurationLocked = false {
        didSet {
            if !isConfigurationLocked {
                applySelection()
            }
        }
    }

    let screen: ScreenModel
    @ObservationIgnored let gateway = CaptureSessionGateway()
    /// The display's stream for the take being recorded.
    @ObservationIgnored private var screenCapture: ScreenCapture?
    @ObservationIgnored private let discovery = DeviceDiscovery()
    @ObservationIgnored private let effectsGateway = EffectsGateway()
    @ObservationIgnored private let microphoneModeGateway = MicrophoneModeGateway()
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var configuration: Task<Void, Never>?
    @ObservationIgnored private var hasStarted = false
    /// Whether the current take still wants a recording. Guards against a
    /// stop that arrives while the start is still on its way to the session.
    @ObservationIgnored private var wantsRecording = false
    /// Whether Finder shows the current take when it is saved.
    @ObservationIgnored private var revealsTake = true
    @ObservationIgnored private var eventListener: Task<Void, Never>?
    /// The take being recorded.
    @ObservationIgnored private var currentTake: CurrentTake?

    private struct CurrentTake {
        let take: RecordedTake
        let format: VideoFormat
        var manifest: TakeManifest
    }

    private enum Keys {
        static let camera = "capture.cameraID"
        static let microphone = "capture.microphoneID"
        static let videoFormat = "capture.videoFormat"
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        screen = ScreenModel(defaults: defaults)
        preferredCameraID = defaults.string(forKey: Keys.camera)
        preferredMicrophoneID = defaults.string(forKey: Keys.microphone)
        videoFormat = defaults.string(forKey: Keys.videoFormat).flatMap(VideoFormat.init(rawValue:)) ?? .horizontal
        discovery.onChange = { [weak self] in self?.refreshDevices() }
        effectsGateway.onChange = { [weak self] in self?.refreshCameraState() }
        microphoneModeGateway.onChange = { [weak self] in self?.refreshMicrophoneMode() }
        refreshMicrophoneMode()
        eventListener = Task { [weak self, events = gateway.recordingEvents] in
            for await event in events {
                switch event {
                case .started(let start): self?.recordingStarted(at: start)
                case .markersChanged(let markers): self?.markersChanged(markers)
                case .screenStopped(let reason): self?.screenStopped(reason)
                case .ended(let report): await self?.recordingFinished(report)
                }
            }
        }
    }

    // MARK: - Starting

    /// Asks for permission if needed, then starts the camera.
    func start() async {
        refreshAccess()
        if access.needsRequest {
            _ = await AVCaptureDevice.requestAccess(for: .video)
            _ = await AVCaptureDevice.requestAccess(for: .audio)
            refreshAccess()
        }
        hasStarted = true
        refreshDevices()
    }

    /// Rechecks permission, for when the person comes back from System Settings.
    func recheckAccess() {
        let before = access
        refreshAccess()
        screen.recheckAccess()
        if access != before {
            applySelection()
        }
    }

    func openPrivacySettings(for medium: CaptureAccess.Medium) {
        let pane = switch medium {
        case .camera: "Privacy_Camera"
        case .microphone: "Privacy_Microphone"
        case .screen: "Privacy_ScreenCapture"
        }
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") {
            NSWorkspace.shared.open(url)
        }
    }

    private func refreshAccess() {
        access = CaptureAccess(
            camera: Self.status(AVCaptureDevice.authorizationStatus(for: .video)),
            microphone: Self.status(AVCaptureDevice.authorizationStatus(for: .audio))
        )
    }

    private static func status(_ status: AVAuthorizationStatus) -> CaptureAccess.Status {
        switch status {
        case .authorized: .authorized
        case .denied: .denied
        case .restricted: .restricted
        default: .notDetermined
        }
    }

    // MARK: - Devices

    private func refreshDevices() {
        cameras = discovery.cameras
        microphones = discovery.microphones
        applySelection()
    }

    /// Puts the resolved camera and microphone into the session.
    ///
    /// Configuration calls are chained so they reach the session in the
    /// order they were made, even when devices change in quick succession.
    private func applySelection() {
        guard hasStarted, !isConfigurationLocked else { return }
        let camera = access.canUseCamera ? PreferredSelection.resolve(
            preferred: preferredCameraID,
            available: cameras.map(\.id),
            fallbacks: [discovery.systemPreferredCameraID]
        ) : nil
        let microphone = access.canUseMicrophone ? PreferredSelection.resolve(
            preferred: preferredMicrophoneID,
            available: microphones.map(\.id),
            fallbacks: [discovery.defaultMicrophoneID]
        ) : nil
        let format = videoFormat
        guard camera != activeCameraID || microphone != activeMicrophoneID || format != activeVideoFormat
            || configuration == nil else { return }
        activeCameraID = camera
        activeMicrophoneID = microphone
        activeVideoFormat = format
        effectsGateway.follow(deviceID: camera)

        let previous = configuration
        let gateway = gateway
        configuration = Task { [weak self] in
            await previous?.value
            do {
                let formatSwitch = try await gateway.use(videoDeviceID: camera, audioDeviceID: microphone, videoFormat: format)
                if let formatSwitch {
                    CaptureLog.formatSwitch(formatSwitch)
                }
            } catch {
                self?.errorMessage = error.localizedDescription
            }
            // The camera's format may have changed; the preview and the effects read it again.
            self?.refreshCameraState()
            // A new microphone may not support the chosen mode.
            self?.refreshMicrophoneMode()
        }
    }

    // MARK: - Effects and format

    private func refreshCameraState() {
        effects = EffectsPresentation(effectsGateway.snapshot)
        cameraSize = effectsGateway.formatSize
    }

    func setCenterStage(_ enabled: Bool) {
        effectsGateway.setCenterStage(enabled)
        refreshCameraState()
    }

    func performReaction(_ rawValue: String) {
        effectsGateway.performReaction(rawValue)
    }

    func showVideoEffectsPanel() {
        effectsGateway.showVideoEffectsPanel()
    }

    // MARK: - Microphone mode

    private func refreshMicrophoneMode() {
        microphoneMode = MicrophoneModePresentation(
            preferred: microphoneModeGateway.preferred,
            active: microphoneModeGateway.active
        )
    }

    func showMicrophoneModesPanel() {
        microphoneModeGateway.showMicrophoneModesPanel()
    }

    // MARK: - Recording

    private func recordingStarted(at start: Date) {
        currentTake?.manifest.startedAt = start
        onRecordingStarted?(start)
    }

    /// Writes the markers at once, so that a crash does not lose them.
    private func markersChanged(_ markers: [TakeManifest.Marker]) {
        guard var current = currentTake else { return }
        current.manifest.markers = markers
        currentTake = current
        onMarkerAdded?(markers.count)
        do {
            try current.take.write(current.manifest)
        } catch {
            // The end of the take writes them again, and says so if that fails too.
            Logger.recording.error("Could not write a marker yet: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func screenStopped(_ reason: String) {
        errorMessage = "The screen is no longer being recorded: \(reason). The camera is still recording."
        stopScreen()
    }

    /// Nothing waits for this, so a display that will not stop cannot hold up the take.
    private func stopScreen() {
        guard let capture = screenCapture else { return }
        screenCapture = nil
        Task { await capture.stop() }
    }

    /// Checks the finished take's shape, then hands it to ``finishTake``,
    /// before showing it. The take stays "Saving" until the check, and any
    /// re-crop, is done. The camera is free again once the video is final.
    private func recordingFinished(_ report: TakeRecording.Report) async {
        stopScreen()
        CaptureLog.end(of: report)
        guard let current = currentTake else { return endRecording() }
        currentTake = nil
        if let failure = report.failure {
            errorMessage = "The take did not finish recording: \(failure)"
        } else {
            tellProblems(of: report)
            do {
                try await Self.confirmShape(of: current.take.camera, format: current.format)
            } catch {
                Logger.recording.error("Could not give the take its shape: \(error.localizedDescription, privacy: .public)")
                errorMessage = "The take was saved, but could not be made \(current.format.displayName.lowercased()): "
                    + error.localizedDescription
            }
        }
        finishManifest(of: current, with: report)
        if report.failure == nil {
            releaseDevices()
            await finishTake?(current.take)
            lastTake = current.take
            if revealsTake {
                NSWorkspace.shared.activateFileViewerSelecting(current.take.finderItems)
            }
        } else {
            current.take.discardIfEmpty()
        }
        endRecording()
    }

    private func finishManifest(of current: CurrentTake, with report: TakeRecording.Report) {
        guard report.camera != nil || report.screen != nil else { return }
        var manifest = current.manifest
        manifest.startedAt = report.startedAt
        manifest.duration = report.camera == nil ? nil : report.duration
        manifest.camera = report.camera
        manifest.screen = report.screen
        manifest.screenProblem = report.screenProblem
        manifest.markers = report.markers.isEmpty ? nil : report.markers
        do {
            try current.take.write(manifest)
        } catch {
            errorMessage = "The take was saved, but its \(current.take.manifestName) was not: \(error.localizedDescription)"
        }
    }

    /// The take is saved, but not as the person expects.
    private func tellProblems(of report: TakeRecording.Report) {
        if let note = report.note {
            errorMessage = "The recording stopped early: \(note). The take up to then is saved."
        } else if let problem = report.screenProblem {
            errorMessage = "The take was saved, but its screen recording is not complete: \(problem)."
        }
    }

    /// The self-check on a finished take. If the encoder did not write the
    /// format's shape, the movie is cut to it from the centre and replaced.
    nonisolated private static func confirmShape(of url: URL, format: VideoFormat) async throws {
        let track = try await MovieFile.videoTrack(of: url)
        let shown = track.displayedSize
        if format.hasShape(of: shown) {
            Logger.recording.notice(
                "Take is \(shown, privacy: .public), the \(format.rawValue, privacy: .public) shape; no re-crop needed"
            )
            return
        }
        let crop = VideoCrop(source: shown, format: format)
        Logger.recording.notice("""
            Take is \(shown, privacy: .public), not the \(format.rawValue, privacy: .public) shape: \
            the encoder did not crop it. Fallback: re-cropping to \(crop.output, privacy: .public) by export
            """)
        try await MovieFile.replace(url, croppingTo: crop, track: track)
        Logger.recording.notice("Fallback re-crop finished; the take is now \(crop.output, privacy: .public)")
    }

    private func endRecording() {
        releaseDevices()
        onRecordingEnded?()
    }

    /// Lets device and format changes through again.
    private func releaseDevices() {
        wantsRecording = false
        if isConfigurationLocked {
            isConfigurationLocked = false
        }
    }
}

extension CaptureModel: TakeRecorder {

    func startRecording(script: TakeManifest.Script?) {
        wantsRecording = true
        revealsTake = true
        isConfigurationLocked = true
        let pendingConfiguration = configuration
        let display = screen.displayToRecord
        if display == nil, let notice = screen.source.notice {
            // It was ready when the countdown started. The take goes on, and the person hears of it now.
            errorMessage = "\(notice.title). This take records the camera alone."
        }
        Task { [weak self] in
            await pendingConfiguration?.value
            guard let self, wantsRecording else {
                self?.endRecording()
                return
            }
            do {
                let recording = try await startWriting(script: script, display: display)
                if !wantsRecording {
                    gateway.stopRecording()
                } else if let display {
                    await startScreen(display, into: recording)
                }
            } catch {
                errorMessage = "Could not start recording: \(error.localizedDescription)"
                currentTake?.take.discardIfEmpty()
                currentTake = nil
                endRecording()
            }
        }
    }

    private func startWriting(script: TakeManifest.Script?, display: DisplayInfo?) async throws -> TakeRecording {
        let format = videoFormat
        let take = try RecordingFolder.prepareTake(
            movieName: RecordingNaming.fileName(scriptTitle: script?.title, date: .now, format: format),
            recordsScreen: display != nil
        )
        let manifest = TakeManifest(
            startedAt: .now, script: script, display: display.map { .init(name: $0.name, scale: $0.scale) }
        )
        currentTake = CurrentTake(take: take, format: format, manifest: manifest)
        // So that a take cut off by a crash still says what it is.
        try take.write(manifest)
        let (recording, crop) = try await gateway.startRecording(to: take.camera, screenURL: take.screen, format: format)
        CaptureLog.start(of: crop)
        CaptureLog.edgeLight(effectsGateway.snapshot.edgeLight)
        CaptureLog.microphoneMode(preferred: microphoneModeGateway.preferred, active: microphoneModeGateway.active)
        return recording
    }

    /// The camera is already recording, and goes on if this fails.
    private func startScreen(_ display: DisplayInfo, into recording: TakeRecording) async {
        let capture = ScreenCapture()
        screenCapture = capture
        do {
            try await capture.start(display: display.id, excluding: prompterWindowID?(), into: recording)
        } catch {
            let reason = error.localizedDescription
            recording.queue.async { recording.screenStreamFailed(reason) }
        }
    }

    func addMarker(at moment: TimeInterval) {
        gateway.addMarker(at: moment)
    }

    func stopRecording(revealsTake: Bool) {
        self.revealsTake = revealsTake
        wantsRecording = false
        gateway.stopRecording()
        stopScreen()
    }
}
