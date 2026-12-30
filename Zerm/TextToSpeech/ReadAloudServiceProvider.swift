import AppKit
import Foundation

/// Handles the macOS Services menu entry ("Read Aloud with Zerm").
///
/// Reads text exclusively from the pasteboard supplied by AppKit for the service
/// invocation and never touches `NSPasteboard.general`.
@MainActor
final class ReadAloudServiceProvider: NSObject {
    private static let utf8PlainTextType = NSPasteboard.PasteboardType("public.utf8-plain-text")

    private let onReadText: @MainActor (String) -> Void

    init(onReadText: @escaping @MainActor (String) -> Void) {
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
        onReadText(text)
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
