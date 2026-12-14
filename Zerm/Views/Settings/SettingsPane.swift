import SwiftUI

enum SettingsPane: String, CaseIterable, Identifiable {
    case general
    case shortcutsAutomation
    case audio
    case clipboardHistory
    case modelsProviders
    case permissionsPrivacy
    case storageBackup
    case advanced = "advancedDiagnostics"
    case diagnostics

    var id: Self { self }

    var title: LocalizedStringKey {
        switch self {
        case .general: "General"
        case .shortcutsAutomation: "Shortcuts & Automation"
        case .audio: "Audio"
        case .clipboardHistory: "Clipboard History"
        case .modelsProviders: "Models & Providers"
        case .permissionsPrivacy: "Permissions & Privacy"
        case .storageBackup: "Storage & Backup"
        case .advanced: "Advanced"
        case .diagnostics: "Diagnostics"
        }
    }

    var tabTitle: LocalizedStringKey {
        switch self {
        case .general: "General"
        case .shortcutsAutomation: "Shortcuts"
        case .audio: "Audio"
        case .clipboardHistory: "Clipboard History"
        case .modelsProviders: "Models"
        case .permissionsPrivacy: "Privacy"
        case .storageBackup: "Storage"
        case .advanced: "Advanced"
        case .diagnostics: "Diagnostics"
        }
    }

    var description: LocalizedStringKey {
        switch self {
        case .general: "Choose launch behavior, recorder appearance, and update checks."
        case .shortcutsAutomation: "Set dictation shortcuts, paste behavior, and Power Modes."
        case .audio: "Choose microphones and control recording feedback."
        case .clipboardHistory: "Control local clipboard capture, privacy, and storage."
        case .modelsProviders: "Choose local or cloud models and configure their languages."
        case .permissionsPrivacy: "Review system access and privacy controls."
        case .storageBackup: "Review storage use, retention, and portable settings backups."
        case .advanced: "Change experimental audio behavior."
        case .diagnostics: "Review logs and prepare files for troubleshooting."
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .shortcutsAutomation: "command"
        case .audio: "waveform"
        case .clipboardHistory: "clipboard"
        case .modelsProviders: "cpu"
        case .permissionsPrivacy: "hand.raised"
        case .storageBackup: "externaldrive"
        case .advanced: "slider.horizontal.3"
        case .diagnostics: "stethoscope"
        }
    }

    var accessibilityIdentifier: String {
        switch self {
        case .general: "settings-tab-general"
        case .shortcutsAutomation: "settings-tab-shortcuts"
        case .audio: "settings-tab-audio"
        case .clipboardHistory: "settings-tab-clipboard-history"
        case .modelsProviders: "settings-tab-models"
        case .permissionsPrivacy: "settings-tab-privacy"
        case .storageBackup: "settings-tab-storage"
        case .advanced: "settings-tab-advanced"
        case .diagnostics: "settings-tab-diagnostics"
        }
    }

    var paneAccessibilityIdentifier: String {
        switch self {
        case .general: "settings-pane-general"
        case .shortcutsAutomation: "settings-pane-shortcuts"
        case .audio: "settings-pane-audio"
        case .clipboardHistory: "settings-pane-clipboard-history"
        case .modelsProviders: "settings-pane-models"
        case .permissionsPrivacy: "settings-pane-privacy"
        case .storageBackup: "settings-pane-storage"
        case .advanced: "settings-pane-advanced"
        case .diagnostics: "settings-pane-diagnostics"
        }
    }
}
