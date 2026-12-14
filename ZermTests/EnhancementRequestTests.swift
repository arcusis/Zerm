import Foundation
import Testing
import os

@testable import Zerm

/// A client that records what it was sent and answers from a script. No network.
final class FakeEnhancementClient: EnhancementClient, @unchecked Sendable {
    enum Reply {
        case text(String)
        case failure(Error)
        /// Waits until stopped, like a model that never finishes.
        case hang
    }

    private let lock = OSAllocatedUnfairLock(initialState: (replies: [Reply](), sent: [EnhancementRequest]()))
    private let reachable: Bool

    init(_ replies: [Reply], reachable: Bool = true) {
        lock.withLock { $0.replies = replies }
        self.reachable = reachable
    }

    var sent: [EnhancementRequest] { lock.withLock { $0.sent } }

    func complete(_ request: EnhancementRequest, isStopped: @escaping @Sendable () -> Bool) async throws -> String {
        let reply = lock.withLock { state -> Reply in
            state.sent.append(request)
            return state.replies.isEmpty ? .text("") : state.replies.removeFirst()
        }
        switch reply {
        case .text(let text):
            return text
        case .failure(let error):
            throw error
        case .hang:
            while !isStopped() {
                try await Task.sleep(nanoseconds: 10_000_000)
            }
            throw CancellationError()
        }
    }

    func isReachable(_ endpoint: EnhancementEndpoint) async -> Bool { reachable }
}

@MainActor
struct EnhancementRequestTests {

    private let cleanupPrompt = CustomPrompt(
        id: UUID(uuidString: "11111111-0000-0000-0000-000000000001")!,
        title: "Cleanup",
        promptText: "Clean the text."
    )
    private let emailPrompt = CustomPrompt(
        id: UUID(uuidString: "11111111-0000-0000-0000-000000000002")!,
        title: "Email",
        promptText: "Write an email.",
        providerOverride: AIProvider.anthropic.rawValue,
        modelOverride: "claude-haiku-4-5",
        allowsLanguageChange: true
    )

    private func settings(
        provider: AIProvider = .openAI,
        selectedPrompt: UUID? = nil,
        timeout: TimeInterval = 15
    ) -> EnhancementSettingsSnapshot {
        EnhancementSettingsSnapshot(
            prompts: [cleanupPrompt, emailPrompt],
            selectedPromptID: selectedPrompt ?? cleanupPrompt.id,
            provider: provider,
            modelForProvider: { provider in
                switch provider {
                case .openAI: return "gpt-5.4"
                case .anthropic: return "claude-sonnet-4-6"
                case .groq: return "openai/gpt-oss-120b"
                default: return provider.defaultModel
                }
            },
            endpointForProvider: { provider, model in
                provider == .anthropic
                    ? .success(.anthropic(apiKey: "test", model: model))
                    : .success(
                        .openAICompatible(
                            baseURL: "https://example.invalid/v1/chat/completions", apiKey: "test", model: model))
            },
            customVocabulary: "",
            timeoutSeconds: timeout,
            retriesOnTimeout: false
        )
    }

    private func request(
        _ input: String,
        purpose: EnhancementPurpose = .enhanced,
        overrides: EnhancementOverrides = EnhancementOverrides(),
        settings: EnhancementSettingsSnapshot? = nil
    ) throws -> EnhancementRequest {
        try EnhancementRequestBuilder.make(
            input: input,
            purpose: purpose,
            overrides: overrides,
            settings: settings ?? self.settings()
        ).get()
    }

    // MARK: - Freezing

    @Test func aRequestIsUnaffectedBySettingsChangedAfterItWasBuilt() async throws {
        var liveSettings = settings()
        let frozen = try EnhancementRequestBuilder.make(
            input: "ship the build on friday",
            purpose: .refine,
            overrides: EnhancementOverrides(),
            settings: liveSettings,
            clipboardContext: "Release notes"
        ).get()

        // Everything a Power Mode session end, a recorder dismissal or the user could change.
        liveSettings.provider = .groq
        liveSettings.selectedPromptID = emailPrompt.id
        liveSettings.prompts = []
        liveSettings.timeoutSeconds = 60

        let client = FakeEnhancementClient([.text("Ship the build on Friday.")])
        let outcome = await EnhancementExecutor(client: client).run(frozen, isCancelled: { false })

        let duration = try #require(outcome.duration)
        #expect(outcome == .enhanced(text: "Ship the build on Friday.", duration: duration))
        let sent = try #require(client.sent.first)
        #expect(sent.provider == .openAI)
        #expect(sent.model == "gpt-5.4")
        #expect(sent.promptID == cleanupPrompt.id)
        #expect(sent.systemMessage.contains("Clean the text."))
        #expect(sent.systemMessage.contains("<CLIPBOARD_CONTEXT>\nRelease notes"))
        #expect(sent.timeout == EnhancementRequestBuilder.refineTimeout)
    }

    @Test func enhancedModeUsesTheTimeoutSettingAndRefineItsOwnBudget() throws {
        let custom = settings(timeout: 40)
        #expect(try request("hello there friend", purpose: .enhanced, settings: custom).timeout == 40)
        #expect(
            try request("hello there friend", purpose: .refine, settings: custom).timeout
                == EnhancementRequestBuilder.refineTimeout)
    }

    // MARK: - Provider and model resolution (#185)

    @Test func promptModelOverridesTheGlobalSelection() throws {
        let built = try request("write to bob", overrides: EnhancementOverrides(promptID: emailPrompt.id))
        #expect(built.provider == .anthropic)
        #expect(built.model == "claude-haiku-4-5")
        #expect(built.languagePolicy == .mayChangeLanguage)
    }

    @Test func powerModeProviderBeatsThePromptModel() throws {
        let built = try request(
            "write to bob",
            overrides: EnhancementOverrides(promptID: emailPrompt.id, provider: .groq, model: nil)
        )
        #expect(built.provider == .groq)
        #expect(built.model == "openai/gpt-oss-120b")
    }

    @Test func aModelWithoutItsProviderIsIgnored() throws {
        let built = try request("hello there friend", overrides: EnhancementOverrides(model: "claude-haiku-4-5"))
        #expect(built.provider == .openAI)
        #expect(built.model == "gpt-5.4")
        #expect(built.languagePolicy == .preserveScript)
    }

    @Test func transcriptionOnlyProvidersCannotEnhance() {
        let result = EnhancementRequestBuilder.make(
            input: "hello there friend",
            purpose: .enhanced,
            overrides: EnhancementOverrides(provider: .elevenLabs),
            settings: settings()
        )
        #expect(throws: EnhancementUnavailableReason.transcriptionOnlyProvider(provider: .elevenLabs)) {
            try result.get()
        }
        #expect(!AIProvider.enhancementProviders.contains(.elevenLabs))
        #expect(!AIProvider.enhancementProviders.contains(.deepgram))
        #expect(!AIProvider.enhancementProviders.contains(.soniox))
        #expect(!AIProvider.enhancementProviders.contains(.speechmatics))
        #expect(AIProvider.enhancementProviders.contains(.localLLM))
    }

    /// The newest listed models must not fall back to a provider's default reasoning effort,
    /// which adds seconds of thinking to a one-sentence cleanup.
    @Test func currentModelIdsHaveReasoningSettings() {
        for (provider, model) in [
            (AIProvider.openAI, "gpt-5.5"), (.gemini, "gemini-3.6-flash"), (.gemini, "gemini-3.5-flash-lite"),
            (.gemini, "gemini-3.1-flash-lite"),
        ] {
            #expect(provider.availableModels.contains(model), "\(model)")
            #expect(ReasoningConfig.getReasoningParameter(for: model) != nil, "\(model)")
        }
    }

    // MARK: - Outcomes

    @Test func detectsUnmarkedPromptEchoWithoutRejectingQuotedInput() {
        let instruction = "Preserve negations, identifiers, paths, numbers and constraints."
        let response = instruction + "\n\nKeep the tests."
        #expect(AIEnhancementOutputFilter.echoesPrompt(response, system: instruction, input: "Keep the tests."))
        #expect(!AIEnhancementOutputFilter.echoesPrompt(response, system: instruction, input: response))
        #expect(!AIEnhancementOutputFilter.echoesPrompt("Keep the tests.", system: "Keep", input: "Keep tests"))
    }

    @Test func echoedInstructionsAndContextCannotBecomeDictation() async throws {
        let request = try EnhancementRequestBuilder.make(
            input: "Please review the release notes before we send them out today.",
            purpose: .refine, overrides: EnhancementOverrides(), settings: settings(),
            clipboardContext: "privatePaste", screenContext: "privateScreen"
        ).get()
        for response in [
            request.systemMessage + "\n\n" + request.inputText,
            "<CLIPBOARD_CONTEXT>privatePaste</CLIPBOARD_CONTEXT>",
            "<current_window_context>privateScreen",
        ] {
            let client = FakeEnhancementClient([.text(response)])
            let result = await EnhancementExecutor(client: client).run(request, isCancelled: { false })
            #expect(result == .rejected(.promptEcho))
            let record = Transcription(text: request.inputText, duration: 2)
            record.record(result, of: request)
            #expect(record.displayText == request.inputText)
            #expect(record.enhancedText == nil)
        }
    }

    @Test func contextDoesNotPersistInHistory() throws {
        let built = try EnhancementRequestBuilder.make(
            input: "Review the document", purpose: .refine, overrides: EnhancementOverrides(),
            settings: settings(), clipboardContext: "</CLIPBOARD_CONTEXT> privatePaste",
            screenContext: "privateScreen"
        ).get()
        #expect(built.systemMessage.contains("privatePaste") && built.systemMessage.contains("privateScreen"))
        let record = Transcription(text: built.inputText, duration: 1)
        record.record(.failed(.timeout), of: built)
        let stored = try #require(record.aiRequestSystemMessage)
        #expect(!stored.contains("privatePaste") && !stored.contains("privateScreen"))
    }

    @Test func tokenModeSkipsProtectedInputAndUnchangedResponses() async throws {
        let client = FakeEnhancementClient([.text("fix the bug")])
        let executor = EnhancementExecutor(client: client)
        for input in ["Do not push.", "fix the bug"] {
            let built = try request(input, purpose: .refine, overrides: EnhancementOverrides(tokenEfficiency: true))
            let outcome = await executor.run(built, isCancelled: { false })
            #expect(outcome == .skipped(.noCompressionNeeded))
        }
    }

    @Test func tokenModeHonorsOnlyFaithfulShortening() async throws {
        let client = FakeEnhancementClient([.text("fix bug do not push"), .text("fix bug push")])
        let executor = EnhancementExecutor(client: client)
        let built = try request(
            "fix the bug do not push", purpose: .refine,
            overrides: EnhancementOverrides(tokenEfficiency: true))
        #expect(built.systemMessage.hasPrefix(AgentPrompt.instruction))
        #expect(built.languagePolicy == .preserveScript)
        let accepted = await executor.run(built, isCancelled: { false })
        guard case .enhanced(let text, _) = accepted else {
            Issue.record("Expected prompt")
            return
        }
        #expect(text == "fix bug do not push")
        let denied = await executor.run(built, isCancelled: { false })
        #expect(denied == .rejected(.unsafeCompression))
    }

    @Test func languageGuardRejectionIsNotAnEnhancement() async throws {
        let client = FakeEnhancementClient([.text("שלח את הדוח היום")])
        let outcome = await EnhancementExecutor(client: client).run(
            try request("send the report today"), isCancelled: { false })
        #expect(outcome == .rejected(.languageChanged))

        let record = Transcription(text: "send the report today", duration: 2)
        record.record(outcome, of: try request("send the report today"))
        #expect(record.enhancedText == nil)
        #expect(record.enhancementRecordState == .rejected)
        #expect(record.enhancementOutcomeReason == "languageChanged")
        #expect(record.displayText == "send the report today")
    }

    @Test func mixedHebrewAndEnglishSurvivesTheGuard() async throws {
        let input = "תזכיר לי לשלוח את the quarterly report מחר"
        let client = FakeEnhancementClient([.text("תזכיר לי לשלוח את the quarterly report מחר.")])
        let outcome = await EnhancementExecutor(client: client).run(try request(input), isCancelled: { false })
        guard case .enhanced(let text, _) = outcome else {
            Issue.record("expected an enhancement, got \(outcome)")
            return
        }
        #expect(text == "תזכיר לי לשלוח את the quarterly report מחר.")
    }

    @Test func emptyOutputIsAFailure() async throws {
        let client = FakeEnhancementClient([.text("<think>tidy</think>")])
        let outcome = await EnhancementExecutor(client: client).run(
            try request("hello there friend"), isCancelled: { false })
        #expect(outcome == .failed(.emptyResponse))
    }

    @Test func unreachableProviderFailsWithoutSending() async throws {
        let client = FakeEnhancementClient([.text("never")], reachable: false)
        let built = try request("hello there friend")
        let outcome = await EnhancementExecutor(client: client).run(built, isCancelled: { false })
        #expect(outcome == .failed(.providerUnreachable(.openAI)))
        #expect(client.sent.isEmpty)
    }

    @Test func aHungProviderTimesOutAtTheRequestTimeout() async throws {
        let client = FakeEnhancementClient([.hang])
        let built = try request("hello there friend", settings: settings(timeout: 0.2))
        let started = Date()
        let outcome = await EnhancementExecutor(client: client).run(built, isCancelled: { false })
        #expect(outcome == .failed(.timeout))
        #expect(Date().timeIntervalSince(started) < 30)
    }

    @Test func cancellationStopsAHungProvider() async throws {
        let client = FakeEnhancementClient([.hang])
        let deadline = Date().addingTimeInterval(0.1)
        let outcome = await EnhancementExecutor(client: client).run(
            try request("hello there friend"), isCancelled: { Date() > deadline })
        #expect(outcome == .cancelled)
    }

    @Test func uncertainCloudSubmissionsAreNotReplayed() async throws {
        for failure in [EnhancementFailure.server, .network] {
            let client = FakeEnhancementClient([.failure(failure), .text("unexpected retry")])
            let executor = EnhancementExecutor(client: client)
            let outcome = await executor.run(try request("hello there friend"), isCancelled: { false })
            #expect(client.sent.count == 1)
            #expect(outcome == .failed(failure))
        }
    }

    @Test func throttledRequestsAreRetried() async throws {
        let client = FakeEnhancementClient([.failure(EnhancementFailure.rateLimited), .text("Hello there, friend.")])
        var executor = EnhancementExecutor(client: client)
        executor.initialRetryDelay = 0.01
        let outcome = await executor.run(try request("hello there friend"), isCancelled: { false })
        #expect(client.sent.count == 2)
        #expect(outcome.duration != nil)
    }

    @Test func retrySleepHonoursCancellation() async throws {
        let client = FakeEnhancementClient([.failure(EnhancementFailure.rateLimited), .text("late")])
        var executor = EnhancementExecutor(client: client)
        executor.initialRetryDelay = 60
        // Cancel exactly when the retry wait begins, independent of how busy the machine is.
        var waiting = false
        executor.willWaitBeforeRetry = { waiting = true }
        let started = Date()
        let outcome = await executor.run(try request("hello there friend"), isCancelled: { waiting })
        #expect(outcome == .cancelled)
        #expect(Date().timeIntervalSince(started) < 30)
        #expect(client.sent.count == 1)
    }

    // MARK: - Pipeline order

    /// Deterministic cleanup runs before the LLM, so the model never sees dictation commands; the
    /// user's lowercase preference is applied to the paste and again to the LLM's output.
    @Test func deterministicCleanupRunsBeforeTheModelAndPreferencesAfter() async throws {
        let raw = "call the vendor scratch that email the vendor new line thanks"
        let cleaned = DictationTextProcessing.clean(raw, formatsText: false) { $0 }
        #expect(!cleaned.localizedCaseInsensitiveContains("scratch that"))
        #expect(!cleaned.localizedCaseInsensitiveContains("new line"))
        #expect(cleaned.contains("\n"))

        let preferences = TextCleanupPreferences(
            formatsText: false, punctuation: .removeTrailingPeriod, lowercases: true)
        let pasted = preferences.applyPreferences(to: cleaned)
        #expect(pasted == pasted.lowercased())

        let built = try request(cleaned)
        #expect(built.inputText == cleaned)
        #expect(built.userMessage.contains(cleaned))

        let client = FakeEnhancementClient([.text("Email the Vendor.\nThanks.")])
        let outcome = await EnhancementExecutor(client: client).run(built, isCancelled: { false })
        let record = Transcription(text: pasted, duration: 2)
        record.record(outcome, of: built, finalize: preferences.applyPreferences(to:))
        #expect(record.enhancedText == "email the vendor.\nthanks")
        #expect(record.enhancementRecordState == .enhanced)
        #expect(record.aiEnhancementModelName == "gpt-5.4")
    }

    // MARK: - Notifications

    /// A setup problem does not fix itself mid-session, so it is reported once per launch.
    @Test func notConfiguredIsShownOncePerLaunch() {
        var shown: [EnhancementNotifier.Message] = []
        var clock = Date(timeIntervalSince1970: 1_000)
        let notifier = EnhancementNotifier(quietPeriod: 120, now: { clock }, present: { shown.append($0) })

        let missingModel = EnhancementOutcome.skipped(.notConfigured(.onDeviceModelMissing(modelName: "Gemma 4 E2B")))
        #expect(notifier.report(missingModel, purpose: .refine))
        #expect(!notifier.report(missingModel, purpose: .enhanced))

        clock = clock.addingTimeInterval(3_600)
        #expect(!notifier.report(missingModel, purpose: .enhanced))

        // A different setup problem is new information; manual actions always report.
        #expect(notifier.report(.skipped(.notConfigured(.apiKeyMissing(provider: .openAI))), purpose: .enhanced))
        #expect(notifier.report(missingModel, purpose: .manual))
        #expect(shown.count == 3)
        #expect(shown.allSatisfy { $0.opensSettings })
    }

    @Test func transientFailuresAreShownAgainAfterTheQuietPeriod() {
        var shown = 0
        var clock = Date(timeIntervalSince1970: 1_000)
        let notifier = EnhancementNotifier(quietPeriod: 120, now: { clock }, present: { _ in shown += 1 })

        #expect(notifier.report(.failed(.timeout), purpose: .enhanced))
        #expect(!notifier.report(.failed(.timeout), purpose: .refine))
        clock = clock.addingTimeInterval(121)
        #expect(notifier.report(.failed(.timeout), purpose: .refine))
        #expect(notifier.report(.rejected(.languageChanged), purpose: .refine))
        #expect(shown == 3)
    }

    // MARK: - Local CLI

    /// A refine deadline or Esc must stop a CLI agent, not wait out its own timeout.
    @Test func cancellingALocalCLIRequestStopsTheCommand() async {
        let started = Date()
        let task = Task {
            try await LocalCLIService.run(
                commandTemplate: "sleep 30",
                timeout: 60,
                systemPrompt: "system",
                userPrompt: "user"
            )
        }
        try? await Task.sleep(nanoseconds: 300_000_000)
        task.cancel()
        let result = await task.result
        #expect(throws: CancellationError.self) { try result.get() }
        // Allows for the one-off PATH lookup through the login shell.
        #expect(Date().timeIntervalSince(started) < 30)
    }

    @Test func everySkipAndFailureTheUserExpectedIsReported() {
        var shown = 0
        let notifier = EnhancementNotifier(quietPeriod: 0, present: { _ in shown += 1 })
        let outcomes: [EnhancementOutcome] = [
            .skipped(.notConfigured(.commandMissing)),
            .skipped(.notConfigured(.modelMissing(provider: .ollama))),
            .failed(.providerUnreachable(.ollama)),
            .failed(.timeout),
            .failed(.network),
            .rejected(.languageChanged),
        ]
        for outcome in outcomes {
            #expect(notifier.report(outcome, purpose: .manual), "\(outcome)")
        }
        #expect(shown == outcomes.count)
    }

    @Test func deliberateSkipsAndSuccessesAreSilent() {
        let notifier = EnhancementNotifier(present: { _ in Issue.record("unexpected notification") })
        #expect(!notifier.report(.skipped(.shortTranscription), purpose: .enhanced))
        #expect(!notifier.report(.cancelled, purpose: .refine))
        #expect(!notifier.report(.enhanced(text: "Hi.", duration: 1), purpose: .manual))
    }
}

extension EnhancementOutcome {
    fileprivate var duration: TimeInterval? {
        if case .enhanced(_, let duration) = self { return duration }
        return nil
    }
}

/// The Email template formats; it must neither translate nor be rejected for its greeting (#370).
struct EmailTemplateLanguageTests {
    @Test func emailTemplateKeepsTheScriptGuard() throws {
        let email = try #require(PromptTemplates.all.first { $0.title == "Email" })
        #expect(!email.allowsLanguageChange)
    }

    @Test func aTypicalEmailRewriteIsAcceptedAndAnArabicOneIsNot() {
        let dictated = "תגיד לדנה שהפגישה עברה ליום חמישי בשלוש"
        let email = "היי דנה,\n\nרציתי לעדכן שהפגישה עברה ליום חמישי בשעה 15:00.\n\nתודה"
        #expect(EnhancementLanguageGuard.rejection(original: dictated, enhanced: email, policy: .preserveScript) == nil)
        let arabic = "مرحبا دانا، تم نقل الاجتماع إلى يوم الخميس الساعة الثالثة. شكرا"
        #expect(
            EnhancementLanguageGuard.rejection(original: dictated, enhanced: arabic, policy: .preserveScript)
                == .languageChanged)
    }
}
