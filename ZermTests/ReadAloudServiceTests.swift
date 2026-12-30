import AppKit
import Foundation
import Testing

@testable import Zerm

struct ReadAloudServiceTests {
    @Test @MainActor func extractsStringFromServicePasteboardWithoutTouchingGeneralPasteboard() {
        var received: [String] = []
        let provider = ReadAloudServiceProvider { text in
            received.append(text)
        }

        let serviceBoard = NSPasteboard.withUniqueName()
        defer { serviceBoard.releaseGlobally() }
        serviceBoard.clearContents()
        serviceBoard.setString("  Read this selection aloud.  \n", forType: .string)

        let generalChangeCountBefore = NSPasteboard.general.changeCount
        var errorMessage: NSString?
        provider.readAloudService(serviceBoard, userData: nil, error: &errorMessage)

        #expect(errorMessage == nil)
        #expect(received == ["Read this selection aloud."])
        #expect(NSPasteboard.general.changeCount == generalChangeCountBefore)
    }

    @Test @MainActor func extractsUTF8PlainTextFromServicePasteboard() {
        var received: [String] = []
        let provider = ReadAloudServiceProvider { text in
            received.append(text)
        }

        let serviceBoard = NSPasteboard.withUniqueName()
        defer { serviceBoard.releaseGlobally() }
        serviceBoard.clearContents()
        let utf8Type = NSPasteboard.PasteboardType("public.utf8-plain-text")
        let payload = "שלום Zerm world".data(using: .utf8)!
        serviceBoard.setData(payload, forType: utf8Type)

        var errorMessage: NSString?
        provider.readAloudService(serviceBoard, userData: nil, error: &errorMessage)

        #expect(errorMessage == nil)
        #expect(received == ["שלום Zerm world"])
    }

    @Test @MainActor func rejectsEmptyAndWhitespaceOnlyServicePasteboards() {
        var received: [String] = []
        let provider = ReadAloudServiceProvider { text in
            received.append(text)
        }

        let emptyBoard = NSPasteboard.withUniqueName()
        defer { emptyBoard.releaseGlobally() }
        emptyBoard.clearContents()

        var emptyError: NSString?
        provider.readAloudService(emptyBoard, userData: nil, error: &emptyError)
        #expect(received.isEmpty)
        #expect(emptyError != nil)

        let whitespaceBoard = NSPasteboard.withUniqueName()
        defer { whitespaceBoard.releaseGlobally() }
        whitespaceBoard.clearContents()
        whitespaceBoard.setString("   \n\t  ", forType: .string)

        var whitespaceError: NSString?
        provider.readAloudService(whitespaceBoard, userData: nil, error: &whitespaceError)
        #expect(received.isEmpty)
        #expect(whitespaceError != nil)
    }

    @Test func infoPlistDeclaresReadAloudWithZermService() throws {
        let services = try #require(
            Bundle(for: AppDelegate.self).object(forInfoDictionaryKey: "NSServices") as? [[String: Any]]
        )
        let entry = try #require(
            services.first { ($0["NSMessage"] as? String) == "readAloudService" }
        )
        let menuItem = try #require(entry["NSMenuItem"] as? [String: String])
        let sendTypes = try #require(entry["NSSendTypes"] as? [String])

        #expect(menuItem["default"] == "Read Aloud with Zerm")
        #expect(entry["NSPortName"] as? String == "Zerm")
        #expect(sendTypes.contains("NSStringPboardType"))
        #expect(sendTypes.contains("public.utf8-plain-text"))
    }

    @Test @MainActor func speakFromServiceDoesNothingWhenReadAloudIsDisabled() {
        let defaults = UserDefaults.standard
        let previous = defaults.object(forKey: TTSSettings.Keys.enabled)
        defer {
            if let previous {
                defaults.set(previous, forKey: TTSSettings.Keys.enabled)
            } else {
                defaults.removeObject(forKey: TTSSettings.Keys.enabled)
            }
        }

        defaults.set(false, forKey: TTSSettings.Keys.enabled)
        let controller = TTSController()
        controller.speakFromService("Hello from service")
        #expect(!controller.isSpeaking)
    }
}
