import AVFoundation
import AppKit
import Foundation
import SwiftData
import SwiftUI
import os

@MainActor
class ZermEngine: NSObject, ObservableObject {
    @Published var recordingState: RecordingState = .idle {
        didSet {
            if recordingState != oldValue { DictationLatency.shared.record(recordingState) }
        }
    }
    @Published var shouldCancelRecording = false
    let sessionKindStore = ZermRecordingSessionKindStore()

    var activeSessionKind: ZermRecordingSessionKind {
        sessionKindStore.activeSessionKind
    }
    var partialTranscript: String = ""
    var currentSession: TranscriptionSession?
    /// The configuration of the recording in progress, resolved when it started, and the choices
    /// made in the recorder during it. Handed to the pipeline, by value, when recording stops.
    let dictationSession = DictationSessionTracker()

    let recorder = Recorder()
    var recordedFile: URL? = nil
    let recordingsDirectory: URL

    // Injected managers
    let whisperModelManager: WhisperModelManager
    let transcriptionModelManager: TranscriptionModelManager
    weak var recorderUIManager: RecorderUIManager?

    let modelContext: ModelContext
    internal let serviceRegistry: TranscriptionServiceRegistry
    let enhancementService: AIEnhancementService?
    private let pipeline: TranscriptionPipeline

    let logger = Logger(subsystem: "com.arcusis.zerm", category: "ZermEngine")
    private var autoStopTask: Task<Void, Never>?
    /// Per-run token: cancel/new recording invalidates prior pipeline so late
    /// results cannot paste stale text or dismiss a newer session.
    private(set) var pipelineRunToken = UUID()
    private var pipelineTask: Task<Void, Never>?
    private var busyWatchdogTask: Task<Void, Never>?
    private var memoryPressureSource: DispatchSourceMemoryPressure?
    private var shaarStartTarget: (generation: Int, target: ShaarDictationTarget)?
    private var activeShaarSessionGeneration = 0

    init(
        modelContext: ModelContext,
        whisperModelManager: WhisperModelManager,
        transcriptionModelManager: TranscriptionModelManager,
        enhancementService: AIEnhancementService? = nil
    ) {
        self.modelContext = modelContext
        self.whisperModelManager = whisperModelManager
        self.transcriptionModelManager = transcriptionModelManager
        self.enhancementService = enhancementService

        let appSupportDirectory = AppStoragePaths.root
        self.recordingsDirectory = appSupportDirectory.appendingPathComponent("Recordings")

        self.serviceRegistry = TranscriptionServiceRegistry(
            modelProvider: whisperModelManager,
            modelsDirectory: whisperModelManager.modelsDirectory,
            modelContext: modelContext
        )
        self.pipeline = TranscriptionPipeline(
            modelContext: modelContext,
            serviceRegistry: serviceRegistry,
            enhancementService: enhancementService
        )

        super.init()

        setupNotifications()
        createRecordingsDirectoryIfNeeded()
        startMemoryPressureMonitor()
    }

    private func createRecordingsDirectoryIfNeeded() {
        do {
            try FileManager.default.createDirectory(
                at: recordingsDirectory, withIntermediateDirectories: true, attributes: nil)
        } catch {
            logger.error("❌ Error creating recordings directory: \(error.localizedDescription, privacy: .public)")
        }
    }

    func getEnhancementService() -> AIEnhancementService? {
        return enhancementService
    }

    // MARK: - Toggle Record

    func toggleRecord(powerModeId: UUID? = nil) async {
        logger.notice("toggleRecord called – state=\(String(describing: self.recordingState), privacy: .public)")

        switch recordingState {
        case .recording:
            await stopRecordingAndTranscribe()
        case .idle:
            await startRecording(powerModeId: powerModeId, sessionKind: .dictation)
        default:
            logger.notice(
                "toggleRecord ignored while lifecycle is busy (state=\(String(describing: self.recordingState), privacy: .public))"
            )
        }
    }

    /// Starts or stops a dedicated Shaar Voice Command recording session.
    /// Normal dictation never enters this mode, and voice command sessions never paste or save to history.
    func toggleVoiceCommand() async {
        logger.notice(
            "toggleVoiceCommand called – state=\(String(describing: self.recordingState), privacy: .public), sessionKind=\(String(describing: self.activeSessionKind), privacy: .public)"
        )

        switch recordingState {
        case .recording:
            guard activeSessionKind == .shaarVoiceCommand else {
                logger.notice("toggleVoiceCommand ignored while normal dictation is active")
                return
            }
            await stopRecordingAndTranscribe()
        case .idle:
            await startRecording(powerModeId: nil, sessionKind: .shaarVoiceCommand)
        default:
            logger.notice(
                "toggleVoiceCommand ignored while lifecycle is busy (state=\(String(describing: self.recordingState), privacy: .public))"
            )
        }
    }

    /// Stops capture, then transcribes and pastes, or keeps the audio in History when the
    /// recording was cancelled or produced nothing.
    private func stopRecordingAndTranscribe() async {
        dictationSession.stop()
        cancelAutoStopMonitor()
        partialTranscript = ""
        setState(.transcribing)
        await recorder.stopRecordingAndWaitUntilFinalized()

        let sessionKind = sessionKindStore.takeKind(for: activeShaarSessionGeneration)

        if let recordedFile {
            let inspection = RecordingAudioStore.inspect(recordedFile)
            if shouldCancelRecording {
                invalidatePipelineRun()
                currentSession?.cancel()
                currentSession = nil
                if sessionKind == .shaarVoiceCommand {
                    try? FileManager.default.removeItem(at: recordedFile)
                    setState(.idle)
                    await cleanupResources()
                    return
                }
                if let inspection, inspection.hasAudio {
                    persistPreservedRecording(
                        file: recordedFile,
                        duration: inspection.duration,
                        message: String(localized: "Recording saved — transcription was cancelled. Retry from History.")
                    )
                }
                setState(.idle)
                await cleanupResources()
            } else if let inspection, inspection.hasAudio {
                if sessionKind == .shaarVoiceCommand {
                    await runVoiceCommandPipeline(audioURL: recordedFile)
                } else {
                    let transcription = Transcription(
                        text: "",
                        duration: inspection.duration,
                        audioFileURL: recordedFile.absoluteString,
                        transcriptionStatus: .pending
                    )
                    modelContext.insert(transcription)
                    try? modelContext.save()
                    NotificationCenter.default.post(name: .transcriptionCreated, object: transcription)

                    await runPipeline(on: transcription, audioURL: recordedFile)
                }
            } else {
                let fileBytes = inspection?.byteCount ?? 0
                logger.error(
                    "Recording finalized with no audio bytes path=\(recordedFile.lastPathComponent, privacy: .public) size=\(fileBytes, privacy: .public)"
                )
                NotificationManager.shared.showNotification(
                    title: String(
                        localized: "Recording produced no audio — the microphone may have dropped. Try again."),
                    type: .error,
                    duration: 5.0
                )
                setState(.idle)
                await cleanupResources()
            }
        } else {
            logger.error("❌ No recorded file found after stopping recording")
            DebugLogger.shared.log("ZermEngine", "no recorded file after stopping recording")
            invalidatePipelineRun()
            currentSession?.cancel()
            currentSession = nil
            setState(.idle)
            await cleanupResources()
        }
    }

    /// Starts capture once a model can transcribe it; the Power Mode and its model resolve
    /// after the audio hardware is running.
    private func startRecording(powerModeId: UUID?, sessionKind: ZermRecordingSessionKind = .dictation) async {
        logger.notice("toggleRecord: entering start-recording branch")
        // The Power Mode, and with it the model, is only known once the recording has started, so
        // this only rules out recordings no model could transcribe. A Power Mode's own model can
        // stand in for a global model that is missing or unusable.
        let usableModels = transcriptionModelManager.usableModels
        let globalModel = transcriptionModelManager.currentTranscriptionModel
        let anyModelCanTranscribe =
            DictationSessionConfiguration.sessionModel(
                powerMode: nil, globalModel: globalModel, usableModels: usableModels) != nil
            || PowerModeManager.shared.configurations.contains {
                $0.isEnabled
                    && DictationSessionConfiguration.sessionModel(
                        powerMode: $0, globalModel: nil, usableModels: usableModels) != nil
            }
        guard anyModelCanTranscribe else {
            notifyNoUsableModel(globalModel)
            return
        }
        shouldCancelRecording = false
        partialTranscript = ""
        invalidatePipelineRun()
        let sessionGeneration = dictationSession.begin(powerModeId: powerModeId)
        activeShaarSessionGeneration = sessionGeneration
        sessionKindStore.bind(generation: sessionGeneration, kind: sessionKind)
        shaarStartTarget = nil
        setState(.starting)

        requestRecordPermission { [self] granted in
            if granted {
                let fileName = "\(UUID().uuidString).wav"
                let permanentURL = self.recordingsDirectory.appendingPathComponent(fileName)
                self.recordedFile = permanentURL

                let pendingChunks = OSAllocatedUnfairLock(initialState: [Data]())
                self.recorder.onAudioChunk = { data in
                    pendingChunks.withLock { $0.append(data) }
                }

                self.logger.notice("toggleRecord: starting audio hardware")

                self.recorder.startRecording(toOutputFile: permanentURL) { result in
                    Task { @MainActor [self] in
                        do {
                            try result.get()
                            self.logger.notice("toggleRecord: audio hardware started successfully")

                            // The start cue is the user's signal to speak, so it waits for the
                            // first real audio, not only a running audio unit: a Bluetooth
                            // headset sends digital silence for 0.6–0.9 s while its call link
                            // comes up, and words spoken into that were lost. Audio is recorded
                            // throughout; a device that stays silent starts after the timeout.
                            if !(await self.recorder.waitForFirstAudio(timeout: 1.5)) {
                                DebugLogger.shared.log(
                                    "ZermEngine", "no input audio within 1.5 s of starting; signalling start anyway")
                            }

                            // Cancelled or closed while waiting: no cue; the guard below
                            // keeps what was recorded.
                            if self.recorderUIManager?.isMiniRecorderVisible ?? false, !self.shouldCancelRecording {
                                // Enter .recording only now that CoreAudio is delivering
                                // samples — same reasoning as the start sound below.  Setting
                                // it before hardware init mounted the AudioVisualizer against
                                // a zeroed meter, so it rendered flat bars indistinguishable
                                // from StaticVisualizer and then snapped to life ~280 ms later.
                                self.setState(.recording)
                                self.logger.notice("toggleRecord: state=recording")

                                // Play start sound NOW — CoreAudio is running, so this is
                                // the true "go" cue for the user.  Previously the sound
                                // played ~1 s before hardware init, losing the first words
                                // spoken on the cue. (VoiceInk #572)
                                // Mute only after the cue finishes, and only if still
                                // recording — prevents cancel-during-sound from leaving
                                // output stuck muted (generation + state guard).
                                SoundManager.shared.playStartSound {
                                    Task { @MainActor [weak self] in
                                        guard let self else { return }
                                        guard self.recordingState == .recording,
                                            !self.shouldCancelRecording
                                        else {
                                            return
                                        }
                                        _ = await MediaController.shared.muteSystemAudio()
                                    }
                                }
                            }

                            guard self.recorderUIManager?.isMiniRecorderVisible ?? false, !self.shouldCancelRecording
                            else {
                                self.cancelAutoStopMonitor()
                                MediaController.shared.cancelPendingMute()
                                await MediaController.shared.unmuteSystemAudio()
                                await self.recorder.stopRecordingAndWaitUntilFinalized()
                                if let recordedFile = self.recordedFile,
                                    let inspection = RecordingAudioStore.inspect(recordedFile),
                                    inspection.hasAudio
                                {
                                    self.persistPreservedRecording(
                                        file: recordedFile,
                                        duration: inspection.duration,
                                        message: String(
                                            localized:
                                                "Recording saved — the recorder closed before transcription. Retry from History."
                                        )
                                    )
                                }
                                self.setState(.idle)
                                return
                            }

                            // Resolving can wait on a browser. A recording that stopped or was
                            // replaced meanwhile must not be configured, given a streaming
                            // session, or have context captured for it.
                            let boundKind = self.sessionKindStore.kind(for: sessionGeneration)
                            let powerMode: PowerModeConfig?
                            if boundKind == .shaarVoiceCommand {
                                powerMode = nil
                            } else {
                                let capturedShaarStart = await ShaarDictationTargetGuard.captureStartTarget()
                                guard self.activeShaarSessionGeneration == sessionGeneration,
                                    self.recordingState == .recording,
                                    !self.shouldCancelRecording
                                else {
                                    self.logger.notice("toggleRecord: discarding stale Shaar target for ended session")
                                    return
                                }
                                if let capturedShaarStart {
                                    self.shaarStartTarget = (generation: sessionGeneration, target: capturedShaarStart)
                                }

                                guard
                                    case .resolved(let resolvedPowerMode) = await self.dictationSession.resolvePowerMode(
                                        for: sessionGeneration,
                                        isLive: { self.recordingState == .recording && !self.shouldCancelRecording },
                                        using: {
                                            await ActiveWindowService.shared.resolveConfiguration(
                                                powerModeId: powerModeId,
                                                prefetchedShaarTarget: capturedShaarStart
                                            )
                                        }
                                    )
                                else {
                                    self.logger.notice("toggleRecord: recording ended while its Power Mode resolved")
                                    return
                                }
                                powerMode = resolvedPowerMode
                                if boundKind.modifiesActivePowerMode {
                                    PowerModeManager.shared.setActiveConfiguration(powerMode)
                                }
                            }
                            guard
                                let dictationSession = self.startDictationSession(
                                    powerMode: powerMode, generation: sessionGeneration)
                            else {
                                // Neither this Power Mode nor the global settings have a usable
                                // model. Keep what was recorded so it can be retried from History.
                                DebugLogger.shared.log(
                                    "ZermEngine", "no usable transcription model for this recording; cancelling")
                                self.notifyNoUsableModel(self.transcriptionModelManager.currentTranscriptionModel)
                                self.shouldCancelRecording = true
                                await self.recorderUIManager?.dismissMiniRecorder()
                                return
                            }
                            self.startAutoStopMonitor()

                            if self.recordingState == .recording {
                                let model = dictationSession.transcriptionModel
                                let session = self.serviceRegistry.createSession(
                                    for: model,
                                    onPartialTranscript: { [weak self] partial in
                                        Task { @MainActor in
                                            // A provider can deliver a partial after the
                                            // recording it belongs to has stopped. Without
                                            // this guard that late text lands in the UI of
                                            // whatever session is live now.
                                            guard let self,
                                                self.recordingState == .recording,
                                                !self.shouldCancelRecording,
                                                self.dictationSession.generation == sessionGeneration
                                            else {
                                                return
                                            }
                                            self.partialTranscript = partial
                                        }
                                    }
                                )
                                self.currentSession = session
                                let realCallback = try await LanguagePreference.$operationOverrideCode.withValue(
                                    dictationSession.languageCode
                                ) {
                                    try await session.prepare(model: model)
                                }

                                if let realCallback {
                                    self.recorder.onAudioChunk = realCallback
                                    let buffered = pendingChunks.withLock { chunks -> [Data] in
                                        let result = chunks
                                        chunks.removeAll()
                                        return result
                                    }
                                    for chunk in buffered { realCallback(chunk) }
                                } else {
                                    self.recorder.onAudioChunk = nil
                                    pendingChunks.withLock { $0.removeAll() }
                                }
                            }

                            let model = dictationSession.transcriptionModel
                            Task { [weak self] in
                                await self?.loadTranscriptionModelIfNeeded(model)
                            }

                        } catch {
                            self.cancelAutoStopMonitor()
                            self.logger.error(
                                "❌ Failed to start recording: \(error.localizedDescription, privacy: .public)")
                            self.setState(.idle)
                            self.recordedFile = nil
                            NotificationManager.shared.showNotification(
                                title: String(localized: "Recording failed to start"), type: .error)
                            self.logger.notice("toggleRecord: calling dismissMiniRecorder from error handler")
                            await self.recorderUIManager?.dismissMiniRecorder()
                        }
                    }
                }
            } else {
                logger.error("❌ Recording permission denied.")
                DebugLogger.shared.log("ZermEngine", "recording blocked: microphone permission denied")
                NotificationManager.shared.showNotification(
                    title: String(
                        localized:
                            "Microphone access denied — enable Zerem in System Settings → Privacy & Security → Microphone"
                    ),
                    type: .error,
                    duration: 6.0,
                    actionButton: (
                        label: String(localized: "Open Settings"),
                        action: {
                            if let url = URL(
                                string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")
                            {
                                NSWorkspace.shared.open(url)
                            }
                        }
                    )
                )
                setState(.idle)
                Task { await self.recorderUIManager?.dismissMiniRecorder() }
            }
        }
    }

    // MARK: - State transitions

    /// Single chokepoint for lifecycle transitions (logged + watchdog for stuck states).
    func setState(_ newState: RecordingState) {
        let old = recordingState
        guard old != newState else { return }
        logger.notice(
            "state \(String(describing: old), privacy: .public) → \(String(describing: newState), privacy: .public)")
        recordingState = newState
        restartBusyWatchdogIfNeeded()
    }

    private func invalidatePipelineRun() {
        pipelineRunToken = UUID()
        pipelineTask?.cancel()
        pipelineTask = nil
        busyWatchdogTask?.cancel()
        busyWatchdogTask = nil
    }

    private func restartBusyWatchdogIfNeeded() {
        busyWatchdogTask?.cancel()
        busyWatchdogTask = nil
        let stuckStates: Set<RecordingState> = [.transcribing, .enhancing, .busy, .starting]
        guard stuckStates.contains(recordingState) else { return }
        let tokenAtStart = pipelineRunToken
        let stateAtStart = recordingState
        busyWatchdogTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 180_000_000_000)  // 3 minutes
            guard let self, !Task.isCancelled else { return }
            guard self.pipelineRunToken == tokenAtStart, self.recordingState == stateAtStart else { return }
            self.logger.error(
                "Watchdog: stuck in \(String(describing: stateAtStart), privacy: .public) — recovering to idle")
            DebugLogger.shared.log("ZermEngine", "watchdog: stuck in \(stateAtStart) — force idle")
            self.shouldCancelRecording = true
            self.invalidatePipelineRun()
            self.setState(.idle)
            NotificationManager.shared.showNotification(
                title: String(localized: "Zerem recovered from a stuck state — try again"),
                type: .warning,
                duration: 4.0
            )
        }
    }

    private func startAutoStopMonitor() {
        cancelAutoStopMonitor()

        let defaults = UserDefaults.standard
        // The silence auto-stop is opt-out, but the loop always runs so the
        // dropped-capture watchdog below works regardless of that setting.
        let autoStopEnabled = defaults.bool(forKey: "AutoStopAfterSilence")
        let silenceSeconds = max(defaults.double(forKey: "AutoStopSilenceSeconds"), 0.6)
        let minimumRecordingSeconds = max(defaults.double(forKey: "AutoStopMinimumRecordingSeconds"), 0.3)
        let initialSilenceSeconds = max(defaults.double(forKey: "AutoStopInitialSilenceSeconds"), 2.0)
        let levelThreshold = max(defaults.double(forKey: "AutoStopLevelThreshold"), 0.02)
        // If the audio unit dies mid-recording (device unplugged, render error)
        // the input callback stops firing while the engine still believes it is
        // recording — the capture is silently lost and the UI gets stuck. If no
        // audio has arrived for this long after the unit was delivering, treat the
        // recording as dropped and recover.
        let captureStallSeconds = 3.0
        let startedAt = Date()

        autoStopTask = Task { @MainActor [weak self] in
            guard let self else { return }

            var heardSpeech = false
            var lastSpeechAt = startedAt

            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 200_000_000)
                guard !Task.isCancelled else { return }
                guard self.recordingState == .recording else { return }

                let now = Date()
                let elapsed = now.timeIntervalSince(startedAt)

                // Dropped-capture watchdog. `secondsSinceLastAudioInput` is non-nil
                // only once the callback has fired at least once, so this never
                // false-fires during the brief hardware start-up window.
                if let sinceInput = self.recorder.secondsSinceLastAudioInput,
                    sinceInput >= captureStallSeconds
                {
                    self.logger.error(
                        "Recording dropped: no audio input for \(sinceInput, privacy: .public)s — recovering")
                    DebugLogger.shared.log(
                        "ZermEngine",
                        "watchdog: no audio input for \(String(format: "%.1f", sinceInput))s — recording dropped")
                    NotificationManager.shared.showNotification(
                        title: String(localized: "Recording stopped — microphone dropped"),
                        type: .warning,
                        duration: 3.0
                    )
                    // Stop and transcribe whatever was captured before the drop,
                    // then return cleanly to idle so the next press starts fresh.
                    self.stopFromMonitor()
                    return
                }

                let level = max(self.recorder.audioMeter.averagePower, self.recorder.audioMeter.peakPower * 0.65)

                if level >= levelThreshold {
                    heardSpeech = true
                    lastSpeechAt = now
                    continue
                }

                guard autoStopEnabled else { continue }

                if heardSpeech,
                    elapsed >= minimumRecordingSeconds,
                    now.timeIntervalSince(lastSpeechAt) >= silenceSeconds
                {
                    self.logger.notice("Auto-stop: silence threshold reached")
                    DebugLogger.shared.log(
                        "ZermEngine", "auto-stop: silence threshold reached after \(String(format: "%.1f", elapsed))s")
                    self.stopFromMonitor()
                    return
                }

                if !heardSpeech, elapsed >= initialSilenceSeconds {
                    self.logger.notice("Auto-stop: initial silence timeout reached")
                    DebugLogger.shared.log(
                        "ZermEngine",
                        "auto-stop: initial silence timeout, no speech detected in \(String(format: "%.1f", elapsed))s")
                    self.stopFromMonitor()
                    return
                }
            }
        }
    }

    /// Stops the recording on behalf of the auto-stop monitor.
    ///
    /// Must run as a NEW unstructured task, never `await self.toggleRecord()`
    /// from inside `autoStopTask`: toggleRecord's first step cancels that very
    /// task, so the whole stop → transcribe → paste pipeline would then run in
    /// an already-cancelled task. `Task.sleep` inside the transcription timeout
    /// throws CancellationError immediately, and the pipeline discards the
    /// capture as if the user had cancelled — the recording is silently lost.
    private func stopFromMonitor() {
        Task { @MainActor in
            await self.toggleRecord()
        }
    }

    private func cancelAutoStopMonitor() {
        autoStopTask?.cancel()
        autoStopTask = nil
    }

    private func requestRecordPermission(response: @escaping @MainActor (Bool) -> Void) {
        let status = AVCaptureDevice.authorizationStatus(for: .audio)
        DebugLogger.shared.log("ZermEngine", "microphone permission status=\(Self.describe(status))")
        switch status {
        case .authorized:
            // Already on the main actor, and this is a plain enum read — answer inline.
            // Wrapping it in a Task queued the callback behind the recorder panel's
            // first render pass, costing ~310 ms of dead UI on every trigger.
            response(true)
        case .notDetermined:
            Task { @MainActor in
                let granted = await AVCaptureDevice.requestAccess(for: .audio)
                DebugLogger.shared.log("ZermEngine", "microphone permission requested, granted=\(granted)")
                response(granted)
            }
        default:
            response(false)
        }
    }

    private static func describe(_ status: AVAuthorizationStatus) -> String {
        switch status {
        case .authorized: return "authorized"
        case .denied: return "denied"
        case .restricted: return "restricted"
        case .notDetermined: return "notDetermined"
        @unknown default: return "unknown(\(status.rawValue))"
        }
    }

    // MARK: - Dictation session

    /// Explains why a recording cannot be transcribed and offers the Dictation Models page.
    private func notifyNoUsableModel(_ model: (any TranscriptionModel)?) {
        let message: String
        if let model {
            switch model.provider {
            case .whisper, .fluidAudio, .sherpaOnnx:
                message = String(localized: "Model not downloaded — download \(model.displayName) first")
            case .nativeApple:
                message = String(localized: "Apple Speech is not available on this system")
            default:
                message = String(localized: "Add an API key for \(model.displayName) in Settings")
            }
        } else {
            message = String(localized: "No AI Model Selected")
        }
        NotificationManager.shared.showNotification(
            title: message,
            type: .error,
            duration: 5.0,
            actionButton: (
                label: String(localized: "Open Models"),
                action: {
                    MenuBarManager.shared?.openMainWindowAndNavigate(to: "Dictation Models")
                }
            )
        )
    }

    /// Resolves the live recording's configuration once, captures the context its enhancement may
    /// use, and warms the on-device model only when this dictation will actually use it.
    private func startDictationSession(powerMode: PowerModeConfig?, generation: Int) -> DictationSessionConfiguration? {
        let usableModels = transcriptionModelManager.usableModels
        guard
            let model = DictationSessionConfiguration.sessionModel(
                powerMode: powerMode,
                globalModel: transcriptionModelManager.currentTranscriptionModel,
                usableModels: usableModels
            )
        else { return nil }

        let outputMode = DictationOutputMode.effective(
            configured: powerMode?.outputMode ?? DictationOutputMode.current,
            autoSendEnabled: powerMode?.autoSendKey.isEnabled == true
        )
        let triggerWordsMayEnhance = UserDefaults.standard.bool(forKey: "AllowPromptTriggeredEnhancement")

        var clipboardContext: String?
        var screenContext: Task<String?, Never>?
        if let enhancementService {
            if enhancementService.useClipboardContext, outputMode.usesEnhancement || triggerWordsMayEnhance {
                clipboardContext = NSPasteboard.general.string(forType: .string)
            }
            // Existing screen permission covered Enhanced only. Refine needs separate opt-in.
            if outputMode == .enhanced
                || (outputMode == .instantRefine && UserDefaults.standard.bool(forKey: "RefineScreenContext")),
                powerMode?.contextAwareness ?? enhancementService.useScreenCaptureContext
            {
                screenContext = Task { await AIEnhancementService.captureScreenText() }
            }
        }

        let session = DictationSessionConfiguration.resolve(
            powerMode: powerMode,
            globalModel: model,
            usableModels: usableModels,
            globalLanguage: LanguagePreference.selectedCode(),
            globalTextCleanup: .global(),
            clipboardContext: clipboardContext,
            screenContext: screenContext
        )
        dictationSession.setConfiguration(session, for: generation)
        DebugLogger.shared.log(
            "ZermEngine",
            "dictation language=\(session.languageCode) (\(powerMode?.selectedLanguage != nil ? "Power Mode \(powerMode?.name ?? "")" : "Settings")) model=\(session.transcriptionModel.name)"
        )

        // Both AI modes need the on-device model resident by the time transcription ends; a cold
        // load can exhaust a refine's whole budget. Cloud users never load it.
        if let enhancementService, outputMode.usesEnhancement,
            let package = enhancementService.localPackageToWarm(for: session.enhancementOverrides)
        {
            Task { await LocalLLMModelManager.shared.prewarm(role: .enhancement, selected: package) }
        }
        return session
    }

    /// For a recording that stopped before its Power Mode resolved: the app's or default Power
    /// Mode, without waiting on a browser, and without context that was never captured.
    private func fallbackDictationSession() -> DictationSessionConfiguration? {
        let powerMode = ActiveWindowService.shared.resolveConfigurationWithoutURL(
            powerModeId: dictationSession.requestedPowerModeId
        )
        let usableModels = transcriptionModelManager.usableModels
        guard
            let model = DictationSessionConfiguration.sessionModel(
                powerMode: powerMode,
                globalModel: transcriptionModelManager.currentTranscriptionModel,
                usableModels: usableModels
            )
        else { return nil }
        return DictationSessionConfiguration.resolve(
            powerMode: powerMode,
            globalModel: model,
            usableModels: usableModels,
            globalLanguage: LanguagePreference.selectedCode(),
            globalTextCleanup: .global()
        )
    }

    private func loadTranscriptionModelIfNeeded(_ model: any TranscriptionModel) async {
        if model.provider == .whisper {
            guard let localWhisperModel = whisperModelManager.availableModels.first(where: { $0.name == model.name }),
                whisperModelManager.whisperContext == nil
            else { return }
            do {
                try await whisperModelManager.loadModel(localWhisperModel)
            } catch {
                logger.error("❌ Model loading failed: \(error.localizedDescription, privacy: .public)")
            }
        } else if let fluidAudioModel = model as? FluidAudioModel {
            do {
                try await serviceRegistry.fluidAudioTranscriptionService.loadModel(for: fluidAudioModel)
            } catch {
                logger.error(
                    "❌ \(fluidAudioModel.displayName, privacy: .public) failed to load at recording start: \(error.localizedDescription, privacy: .public)"
                )
                DebugLogger.shared.log(
                    "ZermEngine", "model load at recording start failed: \(error.localizedDescription)")
            }
        }
    }

    /// A Power Mode picked in the recorder applies to the recording in progress.
    @objc private func handlePowerModeSelectedInRecorder(_ notification: Notification) {
        guard let config = notification.object as? PowerModeConfig else { return }
        dictationSession.selectPowerMode(config)
    }

    // MARK: - Pipeline Dispatch

    /// History row for a take that must survive even though AI did not run.
    @discardableResult
    private func persistPreservedRecording(
        file: URL,
        duration: TimeInterval,
        message: String
    ) -> Transcription {
        let transcription = Transcription(
            text: message,
            duration: duration,
            audioFileURL: file.absoluteString,
            transcriptionStatus: .failed
        )
        modelContext.insert(transcription)
        try? modelContext.save()
        NotificationCenter.default.post(name: .transcriptionCreated, object: transcription)
        logger.notice(
            "Preserved recording \(file.lastPathComponent, privacy: .public) duration=\(duration, privacy: .public)s")
        return transcription
    }

    private func runPipeline(on transcription: Transcription, audioURL: URL) async {
        guard let dictationSession = self.dictationSession.takeConfiguration(fallback: fallbackDictationSession) else {
            transcription.text = String(localized: "Transcription Failed: No model selected")
            transcription.transcriptionStatus = TranscriptionStatus.failed.rawValue
            try? modelContext.save()
            setState(.idle)
            NotificationManager.shared.showNotification(
                title: String(localized: "Transcription failed: No model selected"),
                type: .error,
                duration: 5.0,
                actionButton: (
                    label: String(localized: "Open Models"),
                    action: {
                        MenuBarManager.shared?.openMainWindowAndNavigate(to: "Dictation Models")
                    }
                )
            )
            return
        }

        // The model reload (started in toggleRecord's Task.detached) runs concurrently
        // with recording.  If the recording was short the load may still be in progress
        // when we reach this point.  Wait for it before running the pipeline so that
        // the first transcription after idle doesn't fail with a nil context.
        // (VoiceInk #614 / Zerm #15)
        // Awaiting the load itself resumes the moment it finishes; the previous 200 ms poll
        // could add up to 200 ms to the first dictation after a model load.
        if whisperModelManager.isModelLoading {
            logger.notice("runPipeline: model is loading, waiting…")
            await whisperModelManager.waitForPendingLoad()
        }

        let session = currentSession
        currentSession = nil
        let capturedShaarTarget: ShaarDictationTarget? =
            if let stored = shaarStartTarget, stored.generation == activeShaarSessionGeneration {
                stored.target
            } else {
                nil
            }
        shaarStartTarget = nil
        let runToken = pipelineRunToken

        // Refine and Read Aloud queue on the same on-device model actor. Read Aloud is
        // something the user just asked for; a refine is speculative, so it gives way.
        RefineInPlaceCoordinator.shared.shouldYield = { [weak self] in
            self?.recorderUIManager?.isReadAloudActive ?? false
        }

        await pipeline.run(
            transcription: transcription,
            audioURL: audioURL,
            dictationSession: dictationSession,
            transcriptionSession: session,
            shaarStartTarget: capturedShaarTarget,
            onStateChange: { [weak self] state in
                guard let self, self.pipelineRunToken == runToken else { return }
                self.setState(state)
            },
            shouldCancel: { [weak self] in
                guard let self else { return true }
                return self.shouldCancelRecording || self.pipelineRunToken != runToken
            },
            isRunStillValid: { [weak self] in
                guard let self else { return false }
                return self.pipelineRunToken == runToken && !self.shouldCancelRecording
            },
            onCleanup: { [weak self] in await self?.cleanupResources() },
            onDismiss: { [weak self] in
                guard let self, self.pipelineRunToken == runToken else { return }
                await self.recorderUIManager?.dismissMiniRecorder()
            }
        )

        shouldCancelRecording = false
        if pipelineRunToken == runToken, recordingState != .idle {
            setState(.idle)
        }
    }

    private func runVoiceCommandPipeline(audioURL: URL) async {
        defer {
            try? FileManager.default.removeItem(at: audioURL)
        }

        guard let dictationSession = self.dictationSession.takeConfiguration(fallback: fallbackDictationSession) else {
            await cleanupResources()
            await recorderUIManager?.dismissMiniRecorder()
            setState(.idle)
            return
        }

        let session = currentSession
        currentSession = nil
        shaarStartTarget = nil
        let runToken = pipelineRunToken

        let result = await pipeline.transcribeForVoiceCommand(
            audioURL: audioURL,
            dictationSession: dictationSession,
            transcriptionSession: session,
            shouldCancel: { [weak self] in
                guard let self else { return true }
                return self.shouldCancelRecording || self.pipelineRunToken != runToken
            },
            isRunStillValid: { [weak self] in
                guard let self else { return false }
                return self.pipelineRunToken == runToken && !self.shouldCancelRecording
            }
        )

        await cleanupResources()
        if pipelineRunToken == runToken {
            await recorderUIManager?.dismissMiniRecorder()
        }

        shouldCancelRecording = false
        if pipelineRunToken == runToken, recordingState != .idle {
            setState(.idle)
        }

        switch result {
        case .success(let transcript):
            let outcome = await ShaarVoiceCommandExecutor.shared.execute(transcript: transcript)
            switch outcome {
            case .executed(let action):
                NotificationManager.shared.showNotification(
                    title: action.localizedMessage(),
                    type: .success,
                    duration: 2.5
                )
            case .failed(let error):
                NotificationManager.shared.showNotification(
                    title: error.localizedMessage(),
                    type: .error,
                    duration: 4.5
                )
            }
        case .failure(let error):
            if !(error is CancellationError) {
                NotificationManager.shared.showNotification(
                    title: TranscriptionPipeline.describeTranscriptionFailure(error),
                    type: .error,
                    duration: 4.5
                )
            }
        }
    }

    // MARK: - Resource Cleanup

    func cleanupResources() async {
        cancelAutoStopMonitor()
        // Whisper stays resident and is released only on memory pressure (see below).
        // FluidAudio sessions and streaming state still need release.
        logger.notice("cleanupResources: releasing non-Whisper resources")
        await serviceRegistry.cleanup()
        logger.notice("cleanupResources: completed")
    }

    /// Releases the Whisper context only when the system is actually short of memory.
    ///
    /// Previously the context was unloaded on a flat 120 s idle timer, which meant any
    /// dictation started more than two minutes after the last one paid a full model reload
    /// (~800 ms for large-v3-turbo-q5_0, measured via ModelPrewarmService) before a single
    /// sample was transcribed. That is the difference between "instant" and "sometimes it
    /// hangs". Keeping the model resident and yielding it on memory pressure gives the fast
    /// path all the time while still being a good citizen when the machine is squeezed.
    private func startMemoryPressureMonitor() {
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        source.setEventHandler { [weak self] in
            guard let self else { return }
            Task { @MainActor in
                guard self.recordingState == .idle else { return }
                self.logger.notice("Memory pressure — releasing Whisper context")
                await self.whisperModelManager.cleanupResources()
                LocalLLMModelManager.shared.unloadIfIdle()
            }
        }
        source.resume()
        memoryPressureSource = source
    }

    // MARK: - Notification Handling

    func setupNotifications() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleLicenseStatusChanged),
            name: .licenseStatusChanged,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handlePromptChange),
            name: .promptDidChange,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handlePowerModeSelectedInRecorder(_:)),
            name: .powerModeSelectedInRecorder,
            object: nil
        )
    }

    @objc func handleLicenseStatusChanged() {
        pipeline.licenseViewModel = LicenseViewModel()
    }

    @objc func handlePromptChange() {
        Task {
            let currentPrompt =
                UserDefaults.standard.string(forKey: "TranscriptionPrompt")
                ?? whisperModelManager.whisperPrompt.transcriptionPrompt
            if let context = whisperModelManager.whisperContext {
                await context.setPrompt(currentPrompt)
            }
        }
    }
}
