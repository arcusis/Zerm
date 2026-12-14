import CoreAudio
import Foundation

// MARK: - Error Types

enum CoreAudioRecorderError: LocalizedError {
    case audioUnitNotFound
    case audioUnitNotInitialized
    case deviceNotAvailable
    case invalidDeviceFormat(sampleRate: Double, channels: UInt32)
    case failedToCreateAudioUnit(status: OSStatus)
    case failedToEnableInput(status: OSStatus)
    case failedToDisableOutput(status: OSStatus)
    case failedToSetDevice(status: OSStatus)
    case failedToGetDeviceFormat(status: OSStatus)
    case failedToSetFormat(status: OSStatus)
    case failedToSetCallback(status: OSStatus)
    case failedToCreateFile(status: OSStatus)
    case failedToSetFileFormat(status: OSStatus)
    case failedToWriteFile(status: OSStatus)
    case failedToInitialize(status: OSStatus)
    case failedToStart(status: OSStatus)

    var errorDescription: String? {
        switch self {
        case .audioUnitNotFound:
            return String(localized: "HAL Output AudioUnit not found")
        case .audioUnitNotInitialized:
            return String(localized: "AudioUnit not initialized")
        case .deviceNotAvailable:
            return String(localized: "Audio device is no longer available")
        case .invalidDeviceFormat(let sampleRate, let channels):
            return String(
                localized: "Audio device reported invalid format (rate=\(Int(sampleRate)), channels=\(Int(channels)))")
        case .failedToCreateAudioUnit(let status):
            return String(localized: "Failed to create AudioUnit: \(Int(status))")
        case .failedToEnableInput(let status):
            return String(localized: "Failed to enable input: \(Int(status))")
        case .failedToDisableOutput(let status):
            return String(localized: "Failed to disable output: \(Int(status))")
        case .failedToSetDevice(let status):
            return String(localized: "Failed to set input device: \(Int(status))")
        case .failedToGetDeviceFormat(let status):
            return String(localized: "Failed to get device format: \(Int(status))")
        case .failedToSetFormat(let status):
            return String(localized: "Failed to set audio format: \(Int(status))")
        case .failedToSetCallback(let status):
            return String(localized: "Failed to set input callback: \(Int(status))")
        case .failedToCreateFile(let status):
            return String(localized: "Failed to create audio file: \(Int(status))")
        case .failedToSetFileFormat(let status):
            return String(localized: "Failed to set file format: \(Int(status))")
        case .failedToWriteFile(let status):
            return String(localized: "The microphone audio file could not be written (status \(Int(status))).")
        case .failedToInitialize(let status):
            return String(localized: "Failed to initialize AudioUnit: \(Int(status))")
        case .failedToStart(let status):
            return String(localized: "Failed to start AudioUnit: \(Int(status))")
        }
    }
}
