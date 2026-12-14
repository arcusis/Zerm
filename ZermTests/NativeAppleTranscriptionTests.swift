import Foundation
import Testing

@testable import Zerm

/// Locale resolution and result-stream behavior of Apple Speech transcription, without audio.
struct NativeAppleTranscriptionTests {

    @Test func autoResolvesToTheCurrentLocale() {
        let resolved = SpeechLocaleResolver.localeCode(
            requestedCode: LanguagePreference.autoCode,
            supportedIdentifiers: ["en-US", "es-MX"],
            locale: Locale(identifier: "es-MX")
        )
        #expect(resolved == "es-MX")
    }

    @Test func baseLanguageResolvesDeterministically() {
        let resolved = SpeechLocaleResolver.localeCode(
            requestedCode: "en",
            supportedIdentifiers: ["en-GB", "en-US", "he-IL"],
            locale: Locale(identifier: "he-IL")
        )
        #expect(resolved == "en-US")
    }

    @Test func exactLocaleMatchIgnoresCaseAndNeverFallsBack() {
        #expect(
            SpeechLocaleResolver.exactLocaleCode(
                requestedCode: "es-mx",
                supportedIdentifiers: ["en-US", "es-MX"]
            ) == "es-MX")
        #expect(
            SpeechLocaleResolver.exactLocaleCode(
                requestedCode: "es-MX",
                supportedIdentifiers: ["en-US", "es-ES"]
            ) == nil)
    }

    @Test func overrideLocaleDoesNotFallBackToAnotherLocale() {
        do {
            _ = try NativeAppleTranscriptionService.overrideLocale(
                "es-MX",
                supportedIdentifiers: ["en-US", "es-ES"]
            )
            Issue.record("Native Apple silently changed an operation's locale")
        } catch let error as NativeAppleTranscriptionService.ServiceError {
            guard case .localeNotSupported = error else {
                Issue.record("Unexpected override-locale error: \(error.localizedDescription)")
                return
            }
        } catch {
            Issue.record("Unexpected override-locale error: \(error.localizedDescription)")
        }
    }

    @Test func operationLanguageOverrideDoesNotMutateStoredDictationPreference() {
        let suiteName = "NativeAppleTranscriptionTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set("en", forKey: LanguagePreference.defaultsKey)

        let duringOperation = LanguagePreference.$operationOverrideCode.withValue("he") {
            LanguagePreference.selectedCode(defaults: defaults)
        }

        #expect(duringOperation == "he")
        #expect(LanguagePreference.selectedCode(defaults: defaults) == "en")
    }

    @Test func resultTimeoutCancelsTheUnderlyingStreamTask() async {
        let resultTask = Task<String, Error> {
            try await Task.sleep(for: .seconds(5))
            return "unexpected"
        }

        do {
            _ = try await NativeAppleTranscriptionService.awaitResult(
                resultTask,
                timeoutNanoseconds: 0
            )
            Issue.record("The Native Apple result stream did not time out")
        } catch let error as NativeAppleTranscriptionService.ServiceError {
            guard case .resultStreamTimedOut = error else {
                Issue.record("Unexpected Native Apple timeout error: \(error.localizedDescription)")
                return
            }
        } catch {
            Issue.record("Unexpected Native Apple timeout error: \(error.localizedDescription)")
        }

        // The timeout can resume the caller before the stream processes cancellation.
        // Join the task so a missed cancellation produces a bounded failure.
        guard case .failure(let error) = await resultTask.result else {
            Issue.record("The underlying result stream completed instead of being cancelled")
            return
        }
        #expect(error is CancellationError)
        #expect(resultTask.isCancelled)
    }
}

/// Dictation passes base language codes, which must reach Apple Speech as a locale of that
/// language, and never as another language (#370).
struct NativeAppleOverrideLanguageTests {
    @Test func aBaseLanguageOverrideGetsALocaleOfThatLanguage() throws {
        #expect(
            try NativeAppleTranscriptionService.overrideLocale("he", supportedIdentifiers: ["ar-SA", "en-US", "he-IL"])
                == "he-IL")
        #expect(
            try NativeAppleTranscriptionService.overrideLocale("ru", supportedIdentifiers: ["en-US", "ru-RU"])
                == "ru-RU")
    }

    @Test func anUnsupportedLanguageIsRefusedNotReplaced() {
        #expect(throws: NativeAppleTranscriptionService.ServiceError.self) {
            try NativeAppleTranscriptionService.overrideLocale("he", supportedIdentifiers: ["ar-SA", "en-US"])
        }
    }

    @Test func autoOverrideResolvesInsteadOfFailing() throws {
        let resolved = try NativeAppleTranscriptionService.overrideLocale(
            LanguagePreference.autoCode, supportedIdentifiers: ["en-US"])
        #expect(resolved == "en-US")
    }
}
