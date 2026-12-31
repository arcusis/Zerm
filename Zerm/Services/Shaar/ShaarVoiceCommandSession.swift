import Foundation

/// Distinguishes a normal dictation recording from a Shaar Voice Command recording.
/// Bound immutably to a recording's `sessionGeneration` when capture starts so UI dismissal
/// can never flip a voice command into normal dictation (or vice versa).
enum ZermRecordingSessionKind: Equatable, Sendable {
    case dictation
    case shaarVoiceCommand

    /// Only normal dictation owns and resets `PowerModeManager.shared.activeConfiguration`.
    /// Voice commands preserve whatever Power Mode was active before the command ran.
    var modifiesActivePowerMode: Bool {
        self == .dictation
    }
}

/// Decision for pressing the Shaar Voice Command shortcut (`Ctrl+Opt+S`).
enum VoiceCommandToggleDecision: Equatable, Sendable {
    case ignore
    case cancelReadAloud
    case startVoiceCommand
    case stopVoiceCommand
    case cancelVoiceCommand
}

/// Tracks immutable `sessionGeneration -> ZermRecordingSessionKind` bindings and computes
/// safe toggle decisions that never cancel or hijack a normal dictation.
final class ZermRecordingSessionKindStore {
    private var kindsByGeneration: [Int: ZermRecordingSessionKind] = [:]
    private(set) var activeGeneration: Int?

    /// Binds `kind` immutably to `generation` when a recording starts.
    func bind(generation: Int, kind: ZermRecordingSessionKind) {
        kindsByGeneration[generation] = kind
        activeGeneration = generation
    }

    /// Returns the kind bound to `generation` without mutating or removing it.
    func kind(for generation: Int) -> ZermRecordingSessionKind {
        kindsByGeneration[generation] ?? .dictation
    }

    /// Returns the kind of the currently active generation (or `.dictation` when none).
    var activeSessionKind: ZermRecordingSessionKind {
        guard let activeGeneration else { return .dictation }
        return kind(for: activeGeneration)
    }

    /// Consumes and returns the kind bound to `generation` when `stopRecordingAndTranscribe`
    /// commits to routing that generation.
    func takeKind(for generation: Int) -> ZermRecordingSessionKind {
        let resolved = kindsByGeneration.removeValue(forKey: generation) ?? .dictation
        if activeGeneration == generation {
            activeGeneration = nil
        }
        return resolved
    }

    /// Pure decision function for `RecorderUIManager.toggleVoiceCommandRecorder()`.
    /// When the mini recorder is visible for a normal dictation in ANY state
    /// (starting, recording, transcribing, enhancing, busy), returns `.ignore` so normal
    /// dictation is never cancelled or interrupted.
    static func toggleDecision(
        isReadAloudActive: Bool,
        isMiniRecorderVisible: Bool,
        isRecording: Bool,
        isIdle: Bool,
        activeSessionKind: ZermRecordingSessionKind
    ) -> VoiceCommandToggleDecision {
        if isReadAloudActive {
            return .cancelReadAloud
        }
        guard isMiniRecorderVisible else {
            return isIdle ? .startVoiceCommand : .ignore
        }
        guard activeSessionKind == .shaarVoiceCommand else {
            return .ignore
        }
        return isRecording ? .stopVoiceCommand : .cancelVoiceCommand
    }
}
