import AppKit
import Foundation

/// Handles the macOS Services menu entry ("Read Aloud with Zerm").
///
/// Reads text exclusively from the pasteboard supplied by AppKit for the service
/// invocation and never touches `NSPasteboard.general`.
@MainActor
final class ReadAloudServiceProvider: NSObject {
    private static let utf8PlainTextType = NSPasteboard.PasteboardType("public.utf8-plain-text")

    /// Returns `nil` when playback started, or a user-facing error message when refused.
    private let onReadText: @MainActor (String) -> String?

    init(onReadText: @escaping @MainActor (String) -> String?) {
        self.onReadText = onReadText
        super.init()
    }

    @objc func readAloudService(
        _ pboard: NSPasteboard,
        userData: String?,
        error: AutoreleasingUnsafeMutablePointer<NSString?>
    ) {
        guard let text = Self.extractText(from: pboard) else {
            error.pointee = NSString(string: String(localized: "No text selected"))
            return
        }
        if let failureMessage = onReadText(text) {
            error.pointee = NSString(string: failureMessage)
        }
    }

    static func extractText(from pboard: NSPasteboard) -> String? {
        let raw: String?
        if let string = pboard.string(forType: .string) {
            raw = string
        } else if let data = pboard.data(forType: utf8PlainTextType) {
            raw = String(data: data, encoding: .utf8)
        } else {
            raw = nil
        }

        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }
}
