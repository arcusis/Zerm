import CoreAudio
import Foundation
import os

final class MediaController: ObservableObject, @unchecked Sendable {

    static let shared = MediaController()
    static let defaultShaarConfirmTimeout: TimeInterval = 0.25
    static let defaultDuckKeepaliveInterval: TimeInterval = 2.0

    struct SystemMuteAdapter: Sendable {
        let getDefaultOutputDevice: @Sendable () -> AudioDeviceID?
        let isSystemAudioMuted: @Sendable (AudioDeviceID) -> Bool
        let setSystemMuted: @Sendable (Bool, AudioDeviceID) -> Bool
    }

    /// Mute & Shaar ducking bookkeeping, guarded as one unit.
    ///
    /// `generation` is what makes a late mute safe to ignore: every start/stop bumps
    /// it, so a mute scheduled behind the start sound can tell whether the recording
    /// it belonged to is still the current one before touching system volume.
    private struct MuteState {
        var didMuteAudio = false
        /// True when Shaar confirmed dictation ducking and system audio was left unmuted (#449).
        var didDuckShaar = false
        /// The output Zerm muted. Unmuting targets it, not whatever the default output is by then,
        /// so switching outputs mid-recording cannot leave the old one muted.
        var mutedDeviceID: AudioDeviceID?
        var wasAudioMutedBeforeRecording = false
        var unmuteTask: Task<Void, Never>?
        var muteTask: Task<Void, Never>?
        var duckKeepaliveTask: Task<Void, Never>?
        var generation = 0

        /// Invalidates in-flight work and returns the new generation.
        mutating func nextGeneration() -> Int {
            generation += 1
            return generation
        }
    }

    // OSAllocatedUnfairLock rather than NSLock: every caller here is async, and
    // NSLock's lock()/unlock() are unavailable from async contexts (a hard error
    // under the Swift 6 language mode) because nothing stops a suspension point
    // from landing between them.
    private let state = OSAllocatedUnfairLock(initialState: MuteState())
    private let persistDefaults: Bool
    private let audioProcessInspector: any AudioProcessInspecting
    private let shaarDuckingClient: any ShaarDuckingClient
    private let shaarConfirmTimeout: TimeInterval
    private let duckKeepaliveInterval: TimeInterval
    private let headphonesCheck: (@Sendable () -> Bool)?
    private let systemMuteAdapter: SystemMuteAdapter?

    @Published var isSystemMuteEnabled: Bool {
        didSet {
            if persistDefaults {
                UserDefaults.standard.set(isSystemMuteEnabled, forKey: "isSystemMuteEnabled")
            }
        }
    }

    @Published var audioResumptionDelay: Double {
        didSet {
            if persistDefaults {
                UserDefaults.standard.set(audioResumptionDelay, forKey: "audioResumptionDelay")
            }
        }
    }

    @Published var skipMuteWithHeadphones: Bool {
        didSet {
            if persistDefaults {
                UserDefaults.standard.set(skipMuteWithHeadphones, forKey: "SkipMuteWithHeadphones")
            }
        }
    }

    private init() {
        self.persistDefaults = true
        self.audioProcessInspector = CoreAudioProcessInspector()
        self.shaarDuckingClient = ShaarLinkClient.shared
        self.shaarConfirmTimeout = Self.defaultShaarConfirmTimeout
        self.duckKeepaliveInterval = Self.defaultDuckKeepaliveInterval
        self.headphonesCheck = nil
        self.systemMuteAdapter = nil
        self.isSystemMuteEnabled = UserDefaults.standard.bool(forKey: "isSystemMuteEnabled")
        self.audioResumptionDelay = UserDefaults.standard.double(forKey: "audioResumptionDelay")
        self.skipMuteWithHeadphones = UserDefaults.standard.bool(forKey: "SkipMuteWithHeadphones")
    }

    /// Testable initializer with injectable CoreAudio inspector, Shaar link client, and mute adapter.
    init(
        isSystemMuteEnabled: Bool = true,
        audioResumptionDelay: Double = 0.0,
        skipMuteWithHeadphones: Bool = false,
        audioProcessInspector: any AudioProcessInspecting = CoreAudioProcessInspector(),
        shaarDuckingClient: any ShaarDuckingClient = ShaarLinkClient.shared,
        shaarConfirmTimeout: TimeInterval = MediaController.defaultShaarConfirmTimeout,
        duckKeepaliveInterval: TimeInterval = MediaController.defaultDuckKeepaliveInterval,
        headphonesCheck: (@Sendable () -> Bool)? = nil,
        systemMuteAdapter: SystemMuteAdapter? = nil
    ) {
        self.persistDefaults = false
        self.audioProcessInspector = audioProcessInspector
        self.shaarDuckingClient = shaarDuckingClient
        self.shaarConfirmTimeout = shaarConfirmTimeout
        self.duckKeepaliveInterval = duckKeepaliveInterval
        self.headphonesCheck = headphonesCheck
        self.systemMuteAdapter = systemMuteAdapter
        self.isSystemMuteEnabled = isSystemMuteEnabled
        self.audioResumptionDelay = audioResumptionDelay
        self.skipMuteWithHeadphones = skipMuteWithHeadphones
    }

    /// Cancels any deferred mute or active Shaar ducking so a quick cancel cannot leave the
    /// system muted or Shaar ducked after a late start-sound completion. Call from stop/cancel paths.
    func cancelPendingMute() {
        let shouldEndDucking = state.withLock { state -> Bool in
            state.muteTask?.cancel()
            state.muteTask = nil
            state.duckKeepaliveTask?.cancel()
            state.duckKeepaliveTask = nil
            let wasDucked = state.didDuckShaar
            state.didDuckShaar = false
            _ = state.nextGeneration()
            return wasDucked
        }
        if shouldEndDucking {
            let client = shaarDuckingClient
            Task { _ = await client.endDictationDucking(timeout: 0.5) }
        }
    }

    /// Mutes system audio (or asks Shaar to duck its own tabs if only Shaar is playing).
    func muteSystemAudio() async -> Bool {
        guard isSystemMuteEnabled else { return false }

        let myGeneration = state.withLock { state -> Int in
            state.unmuteTask?.cancel()
            state.unmuteTask = nil
            state.muteTask?.cancel()
            state.muteTask = nil
            state.duckKeepaliveTask?.cancel()
            state.duckKeepaliveTask = nil
            return state.nextGeneration()
        }

        return await performMute(generation: myGeneration)
    }

    /// Schedules mute after `delay` seconds, cancellable via `cancelPendingMute` / `unmuteSystemAudio`.
    func scheduleMuteSystemAudio(after delay: TimeInterval = 0) {
        guard isSystemMuteEnabled else { return }

        let myGeneration = state.withLock { state -> Int in
            state.unmuteTask?.cancel()
            state.unmuteTask = nil
            state.muteTask?.cancel()
            state.duckKeepaliveTask?.cancel()
            state.duckKeepaliveTask = nil
            return state.nextGeneration()
        }

        let task = Task { [weak self] in
            if delay > 0 {
                try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            }
            guard !Task.isCancelled else { return }
            guard let self else { return }
            _ = await self.performMute(generation: myGeneration)
        }
        state.withLock { $0.muteTask = task }
    }

    private func performMute(generation: Int) async -> Bool {
        guard state.withLock({ $0.generation == generation }) else { return false }

        // Headphones cannot bleed back into the microphone, so there is nothing to
        // protect the transcript from. Checked here rather than at scheduling time so
        // that plugging in — or pulling out — headphones right before speaking counts.
        if skipMuteWithHeadphones, isOutputOnHeadphones() {
            state.withLock { state in
                state.didMuteAudio = false
                state.didDuckShaar = false
                state.wasAudioMutedBeforeRecording = false
            }
            return false
        }

        // #449: When only Shaar is playing audio on speakers, ask Shaar to duck its own tabs
        // over the local link and leave the system volume alone. If Shaar does not confirm
        // quickly, fall through and mute system audio as today.
        if audioProcessInspector.classifyActiveOutput() == .shaarOnly {
            let confirmed = await shaarDuckingClient.startDictationDucking(
                timeout: shaarConfirmTimeout
            )
            if confirmed {
                let claimed = state.withLock { state -> Bool in
                    guard state.generation == generation else { return false }
                    state.didDuckShaar = true
                    state.didMuteAudio = false
                    state.mutedDeviceID = nil
                    state.wasAudioMutedBeforeRecording = false
                    return true
                }
                if claimed {
                    startDuckKeepalive(generation: generation)
                    return true
                } else {
                    // Recording was cancelled while awaiting Shaar confirmation — restore immediately.
                    _ = await shaarDuckingClient.endDictationDucking(timeout: 0.5)
                    return false
                }
            }
            // Re-check generation after awaiting before falling back to system mute.
            guard state.withLock({ $0.generation == generation }) else { return false }
        }

        guard let deviceID = getDefaultOutputDevice() else { return false }

        if isSystemAudioMuted(deviceID) {
            // Already muted before we got here — remember that, so the unmute path
            // does not un-mute something the user muted themselves.
            state.withLock { state in
                state.wasAudioMutedBeforeRecording = !state.didMuteAudio
                if !state.didMuteAudio {
                    state.didMuteAudio = false
                }
                state.didDuckShaar = false
            }
            return true
        }

        state.withLock { $0.wasAudioMutedBeforeRecording = false }

        let success = setSystemMuted(true, on: deviceID)
        let raced = state.withLock { state -> Bool in
            // Only claim mute ownership while this generation is still current.
            guard state.generation == generation else { return success }
            state.didMuteAudio = success
            state.didDuckShaar = false
            state.mutedDeviceID = success ? deviceID : nil
            return false
        }
        if raced {
            // Muted after a cancel landed — undo it rather than stranding the output.
            _ = setSystemMuted(false, on: deviceID)
        }
        return success
    }

    private func startDuckKeepalive(generation: Int) {
        let intervalNs = UInt64(max(0.05, duckKeepaliveInterval) * 1_000_000_000)
        let client = shaarDuckingClient
        let confirmTimeout = shaarConfirmTimeout
        let keepalive = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    try await Task.sleep(nanoseconds: intervalNs)
                } catch {
                    return
                }
                guard let self, !Task.isCancelled else { return }
                let stillActive = self.state.withLock {
                    $0.generation == generation && $0.didDuckShaar
                }
                guard stillActive else { return }

                // If another app starts playing mid-dictation, fall back to muting the Mac.
                if self.audioProcessInspector.classifyActiveOutput() == .otherApps {
                    self.fallbackToSystemMuteMidDictation(generation: generation)
                    return
                }

                let pingOK = await client.pingDictationDucking(timeout: 0.5)
                if pingOK { continue }

                // Failed ping recovery: retry dictation_start once; if that also fails,
                // fall back to muting the Mac as today so dictation stays protected.
                guard !Task.isCancelled else { return }
                let stillDucking = self.state.withLock {
                    $0.generation == generation && $0.didDuckShaar
                }
                guard stillDucking else { return }

                let restarted = await client.startDictationDucking(timeout: confirmTimeout)
                if restarted { continue }

                self.fallbackToSystemMuteMidDictation(generation: generation)
                return
            }
        }
        state.withLock { state in
            guard state.generation == generation, state.didDuckShaar else {
                keepalive.cancel()
                return
            }
            state.duckKeepaliveTask?.cancel()
            state.duckKeepaliveTask = keepalive
        }
    }

    /// Transitions an active Shaar-ducked dictation to normal system mute (e.g. if another app
    /// starts playing mid-dictation or Shaar stops answering pings). `unmuteSystemAudio()` will
    /// restore the system output when dictation ends.
    private func fallbackToSystemMuteMidDictation(generation: Int) {
        let shouldProceed = state.withLock { state -> Bool in
            guard state.generation == generation, state.didDuckShaar else { return false }
            state.didDuckShaar = false
            return true
        }
        guard shouldProceed else { return }

        guard let deviceID = getDefaultOutputDevice() else { return }
        if isSystemAudioMuted(deviceID) {
            state.withLock { state in
                guard state.generation == generation else { return }
                state.wasAudioMutedBeforeRecording = !state.didMuteAudio
                if !state.didMuteAudio {
                    state.didMuteAudio = false
                }
            }
            let client = shaarDuckingClient
            Task { _ = await client.endDictationDucking(timeout: 0.5) }
            return
        }

        let success = setSystemMuted(true, on: deviceID)
        let raced = state.withLock { state -> Bool in
            guard state.generation == generation else { return success }
            state.didMuteAudio = success
            state.mutedDeviceID = success ? deviceID : nil
            state.wasAudioMutedBeforeRecording = false
            return false
        }
        if raced {
            _ = setSystemMuted(false, on: deviceID)
        }
        // Best-effort dictation_end after system mute takes hold so Shaar restores from 10%
        // immediately instead of waiting out the 5-second failsafe.
        let client = shaarDuckingClient
        Task { _ = await client.endDictationDucking(timeout: 0.5) }
    }

    func unmuteSystemAudio() async {
        guard isSystemMuteEnabled else { return }

        let delay = audioResumptionDelay
        let (mutedDeviceID, shouldEndDucking, myGeneration) = state.withLock {
            state -> (AudioDeviceID?, Bool, Int) in
            state.muteTask?.cancel()
            state.muteTask = nil
            state.duckKeepaliveTask?.cancel()
            state.duckKeepaliveTask = nil
            let shouldUnmute = state.didMuteAudio && !state.wasAudioMutedBeforeRecording
            let shouldEndDuck = state.didDuckShaar
            return (shouldUnmute ? state.mutedDeviceID : nil, shouldEndDuck, state.nextGeneration())
        }

        let task = Task { [weak self] in
            if delay > 0 {
                try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            }

            guard let self, !Task.isCancelled else { return }
            guard self.state.withLock({ $0.generation == myGeneration }) else { return }

            if shouldEndDucking {
                _ = await self.shaarDuckingClient.endDictationDucking(timeout: 0.5)
            }
            if let mutedDeviceID {
                _ = self.setSystemMuted(false, on: mutedDeviceID)
            }
            self.state.withLock { state in
                state.didMuteAudio = false
                state.didDuckShaar = false
                state.mutedDeviceID = nil
            }
        }

        state.withLock { $0.unmuteTask = task }
        await task.value
    }

    /// True when the current default output is Bluetooth, the built-in headphone jack, or a
    /// USB device that also exposes an input stream (a headset). Anything else — internal or
    /// external speakers, output-only USB DACs, HDMI, AirPlay — is assumed to play into the room.
    func isOutputOnHeadphones() -> Bool {
        if let headphonesCheck {
            return headphonesCheck()
        }
        guard let deviceID = getDefaultOutputDevice() else { return false }
        return AudioOutputRoute.currentConsideringUserConfirmation(for: deviceID) == .headphones
    }

    private func getDefaultOutputDevice() -> AudioDeviceID? {
        if let systemMuteAdapter {
            return systemMuteAdapter.getDefaultOutputDevice()
        }
        return AudioObjectProperty.uint32(
            AudioObjectID(kAudioObjectSystemObject),
            selector: kAudioHardwarePropertyDefaultOutputDevice
        )
    }

    // Returns the mute elements that are currently readable on the given device
    // (element 0 = master, 1/2 = per-channel for stereo devices).
    // Some USB DACs (Topping, SMSL, etc.) only expose per-channel mute properties,
    // which is why the previous master-only check silently failed on those devices
    // while leaving audio stuck in muted state (VoiceInk #640).
    private func muteableElements(for deviceID: AudioDeviceID) -> [UInt32] {
        // Probe elements: master (0) + first 8 channels
        let candidates: [UInt32] = (0...8).map { UInt32($0) }
        return candidates.filter { element in
            AudioObjectProperty.isSettable(
                deviceID,
                selector: kAudioDevicePropertyMute,
                scope: kAudioDevicePropertyScopeOutput,
                element: element
            )
        }
    }

    private func isSystemAudioMuted(_ deviceID: AudioDeviceID) -> Bool {
        if let systemMuteAdapter {
            return systemMuteAdapter.isSystemAudioMuted(deviceID)
        }
        // Check any mutable element — if the master element is muted, or every
        // channel is muted, consider the device muted.
        return muteableElements(for: deviceID).contains { element in
            AudioObjectProperty.uint32(
                deviceID,
                selector: kAudioDevicePropertyMute,
                scope: kAudioDevicePropertyScopeOutput,
                element: element
            ).map { $0 != 0 } ?? false
        }
    }

    private func setSystemMuted(_ muted: Bool, on deviceID: AudioDeviceID) -> Bool {
        if let systemMuteAdapter {
            return systemMuteAdapter.setSystemMuted(muted, deviceID)
        }
        let elements = muteableElements(for: deviceID)
        guard !elements.isEmpty else { return false }

        var muteValue: UInt32 = muted ? 1 : 0
        let propertySize = UInt32(MemoryLayout<UInt32>.size)
        var anySuccess = false

        for element in elements {
            var address = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyMute,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: element
            )
            if AudioObjectSetPropertyData(deviceID, &address, 0, nil, propertySize, &muteValue) == noErr {
                anySuccess = true
            }
        }
        return anySuccess
    }
}
