import AppKit
import Foundation
import KeyboardShortcuts

extension KeyboardShortcuts.Name {
    /// Dedicated shortcut for Shaar Voice Commands (`⌃⌥S`).
    /// Kept distinct from Read Aloud (`⌃⌥R`) and all other Zerm, Shaar, and macOS shortcuts.
    static let shaarVoiceCommand = Self(
        "shaarVoiceCommand", initial: .init(.s, modifiers: [.control, .option]))
}

/// Checks whether Shaar (`com.arcusis.browser`) is installed on this Mac.
enum ShaarInstallation {
    static func applicationURL(
        urlForApplication: (String) -> URL? = {
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0)
        }
    ) -> URL? {
        urlForApplication(ShaarLinkClient.shaarBundleIdentifier)
    }

    static func isInstalled(
        urlForApplication: (String) -> URL? = {
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0)
        }
    ) -> Bool {
        applicationURL(urlForApplication: urlForApplication) != nil
    }

    /// The Shaar Voice Commands shortcut setting is shown only when Shaar is installed.
    static func shouldShowVoiceCommandShortcut(
        urlForApplication: (String) -> URL? = {
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0)
        }
    ) -> Bool {
        isInstalled(urlForApplication: urlForApplication)
    }
}
