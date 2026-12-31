import CoreAudio
import Foundation

/// Classification of active audio output processes for Shaar audio ducking (#449).
enum AudioPlaybackSources: Equatable, Sendable {
    /// No other application is currently running audio output.
    case none
    /// Only Shaar (and/or its helper processes) is currently running audio output.
    case shaarOnly
    /// At least one non-Shaar, non-Zerm application is playing audio (or inspection failed).
    case otherApps
}

protocol AudioProcessInspecting: Sendable {
    func classifyActiveOutput() -> AudioPlaybackSources
}

/// Inspects CoreAudio process objects (`kAudioHardwarePropertyProcessObjectList`) to determine
/// whether Shaar is the only application currently playing audio output.
struct CoreAudioProcessInspector: AudioProcessInspecting, Sendable {
    static let shaarBundleIdentifierPrefix = "com.arcusis.browser"

    private let selfBundleIdentifier: String?
    private let selfPID: pid_t

    init(
        selfBundleIdentifier: String? = Bundle.main.bundleIdentifier,
        selfPID: pid_t = getpid()
    ) {
        self.selfBundleIdentifier = selfBundleIdentifier
        self.selfPID = selfPID
    }

    func classifyActiveOutput() -> AudioPlaybackSources {
        guard let processObjects = readProcessObjectList() else {
            // Fail safe: if CoreAudio cannot be queried, fall back to system mute as today.
            return .otherApps
        }

        var activeBundleIDs: [String] = []
        for processObject in processObjects {
            guard isRunningOutput(processObject) else { continue }
            if let pid = processPID(processObject), pid == selfPID {
                continue
            }
            let bundleID = processBundleID(processObject) ?? ""
            activeBundleIDs.append(bundleID)
        }

        return Self.classify(
            activeOutputBundleIDs: activeBundleIDs,
            selfBundleID: selfBundleIdentifier
        )
    }

    /// Pure classification helper for deterministic unit testing.
    static func classify(
        activeOutputBundleIDs: [String],
        selfBundleID: String? = Bundle.main.bundleIdentifier
    ) -> AudioPlaybackSources {
        var sawShaar = false
        for rawID in activeOutputBundleIDs {
            let bundleID = rawID.trimmingCharacters(in: .whitespacesAndNewlines)
            if let selfBundleID, !selfBundleID.isEmpty, bundleID == selfBundleID {
                continue
            }
            if isShaarBundleID(bundleID) {
                sawShaar = true
            } else {
                // Unknown/empty bundle ID or any third-party app -> fail safe to system mute.
                return .otherApps
            }
        }
        return sawShaar ? .shaarOnly : .none
    }

    static func isShaarBundleID(_ bundleID: String) -> Bool {
        bundleID == shaarBundleIdentifierPrefix
            || bundleID.hasPrefix(shaarBundleIdentifierPrefix + ".")
    }

    // MARK: - CoreAudio Queries

    private func readProcessObjectList() -> [AudioObjectID]? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyProcessObjectList,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let systemObject = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectHasProperty(systemObject, &address) else { return nil }

        var byteCount: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(systemObject, &address, 0, nil, &byteCount) == noErr
        else {
            return nil
        }
        let count = Int(byteCount) / MemoryLayout<AudioObjectID>.size
        guard count > 0 else { return [] }

        var objects = [AudioObjectID](repeating: 0, count: count)
        let status = objects.withUnsafeMutableBytes { raw in
            AudioObjectGetPropertyData(systemObject, &address, 0, nil, &byteCount, raw.baseAddress!)
        }
        guard status == noErr else { return nil }
        return objects
    }

    private func isRunningOutput(_ processObject: AudioObjectID) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioProcessPropertyIsRunningOutput,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var running: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(processObject, &address, 0, nil, &size, &running) == noErr
        else {
            return false
        }
        return running != 0
    }

    private func processPID(_ processObject: AudioObjectID) -> pid_t? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioProcessPropertyPID,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var pid: pid_t = 0
        var size = UInt32(MemoryLayout<pid_t>.size)
        guard AudioObjectGetPropertyData(processObject, &address, 0, nil, &size, &pid) == noErr
        else {
            return nil
        }
        return pid
    }

    private func processBundleID(_ processObject: AudioObjectID) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioProcessPropertyBundleID,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var cfBundleID: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(processObject, &address, 0, nil, &size, &cfBundleID) == noErr,
            let retained = cfBundleID
        else {
            return nil
        }
        return retained.takeRetainedValue() as String
    }
}
