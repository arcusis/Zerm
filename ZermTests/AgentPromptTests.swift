import CoreFoundation
import Foundation
import Testing

@testable import Zerm

struct AgentPromptTests {
    @Test func compactKeepsConstraintsAndLiterals() {
        let task = "do not delete src/foo.ts or change --timeout 120. Keep שלום."
        #expect(AgentPrompt.compact("Okay, I want you to please " + task) == task)
        #expect(AgentPrompt.compact("Please preserve `git reset` verbatim") == "preserve `git reset` verbatim")
        #expect(AgentPrompt.compact("please\n  keep this") == "please\n  keep this")
        #expect(AgentPrompt.compact("Um, ") == "Um, ")
    }

    @Test func rejectsLostOrInventedInstructions() {
        let task = "fix the bug in src/a.ts do not push --force"
        #expect(AgentPrompt.accepts("fix bug in src/a.ts do not push --force", for: task))
        for bad in [
            "fix bug", "fix bug in src/a.ts do push --force", "fix bug in src/b.ts do not push --force",
            "commit now", "fix bug in src/a.ts do not push", "fix bug in src/a.ts do not push --force!",
        ] {
            #expect(!AgentPrompt.accepts(bad, for: task))
        }
        #expect(!AgentPrompt.accepts("delete b", for: "delete a b"))
        #expect(!AgentPrompt.accepts("run `cmd`", for: "run the `cmd`"))
    }

    @Test func protectsLiteralTargetsAndSpacing() {
        #expect(!AgentPrompt.accepts("print the word", for: "print the word the"))
        #expect(!AgentPrompt.accepts("keep word intact", for: "keep word the intact"))
        #expect(!AgentPrompt.accepts("fix bug", for: "fix  the bug"))
        #expect(!AgentPrompt.accepts("fix\tbug", for: "fix the bug"))
        #expect(!AgentPrompt.canCompress("Pass --name the to script."))
        #expect(!AgentPrompt.canCompress("Do not push."))
        #expect(!AgentPrompt.canCompress("preserve \"the file\" exactly."))
    }

    @Test func vocabularyUsesContextAndProtectsLiterals() {
        let terms = ["Arcusis", "Zerem", "PowerMode"]
        #expect(
            DictationVocabulary.correct("arcusis uses power mode", terms: terms, coding: false)
                == "Arcusis uses PowerMode")
        #expect(
            DictationVocabulary.correct("Anthropic cloud code agent uses A P I", terms: [], coding: true)
                == "Anthropic Claude Code agent uses API")
        #expect(
            DictationVocabulary.correct("cloud code for video codecs", terms: [], coding: true)
                == "cloud code for video codecs")
        #expect(DictationVocabulary.correct("OpenAI codecs", terms: [], coding: true) == "OpenAI Codex")
        let literal = "https://arcusis.com/a_b `arcusis` src/zerem.swift \"power mode\""
        #expect(DictationVocabulary.correct(literal, terms: terms, coding: true) == literal)
    }

    @Test func respectsUserSpellingAndContext() {
        #expect(DictationVocabulary.correct("Xerum zerem", terms: ["Zerm", "Zerem"], coding: false) == "Zerm Zerem")
        #expect(DictationVocabulary.correct("Xerim zerum", terms: ["Zerem"], coding: false) == "Zerem Zerem")
        #expect(DictationVocabulary.correct("Xerum", terms: [], coding: false) == "Xerum")
        #expect(DictationVocabulary.correct("sequel query", terms: [], coding: true) == "SQL query")
        #expect(DictationVocabulary.correct("sequel query", terms: [], coding: false) == "sequel query")
        #expect(DictationVocabulary.correct("kube control get pods", terms: [], coding: true) == "kubectl get pods")
        #expect(DictationVocabulary.correct("“sequel” query", terms: [], coding: true) == "“sequel” query")
        #expect(!AgentPrompt.accepts("run --name now", for: "run --name the now"))
    }

    @Test func legacyModeDoesNotOptIn() throws {
        let original = PowerModeConfig(name: "Code", emoji: "C")
        var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(original)) as? [String: Any])
        json.removeValue(forKey: "tokenEfficiency")
        var mode = try JSONDecoder().decode(PowerModeConfig.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(!mode.tokenEfficiency)
        mode.tokenEfficiency = true
        #expect(try JSONDecoder().decode(PowerModeConfig.self, from: JSONEncoder().encode(mode)).tokenEfficiency)
    }

    @Test func oldSelectionsStayWithTheirProvider() {
        #expect(AIProvider.anthropic.supportedModel("claude-sonnet-4-5") == "claude-sonnet-4-6")
        #expect(AIProvider.gemini.supportedModel("gemini-2.5-flash-lite") == "gemini-3.5-flash-lite")
        #expect(AIProvider.custom.supportedModel("gemini-2.5-flash") == "gemini-2.5-flash")
    }
}

@Suite(.serialized)
struct PowerModeAgentTests {
    @MainActor @Test func localPortIsOptInAndReturnsOnlyScopedData() async throws {
        let bundle = try #require(Bundle.main.bundleIdentifier)
        guard bundle.hasSuffix(".dev") else { return }
        let key = PowerModeAgentPort.key
        let saved = UserDefaults.standard.object(forKey: key)
        defer {
            PowerModeAgentPort.shared.configure(enabled: false)
            UserDefaults.standard.set(saved, forKey: key)
        }
        UserDefaults.standard.set(true, forKey: key)
        PowerModeAgentPort.shared.configure(enabled: true)
        let name = bundle + ".power-modes.v1"
        let response = await Task.detached { () -> Data? in
            guard let port = CFMessagePortCreateRemote(nil, name as CFString) else { return nil }
            var data: Unmanaged<CFData>?
            let input = Data(#"{"action":"list"}"#.utf8)
            guard
                CFMessagePortSendRequest(port, 1, input as CFData, 2, 5, CFRunLoopMode.defaultMode.rawValue, &data)
                    == kCFMessagePortSuccess
            else { return nil }
            return data?.takeRetainedValue() as Data?
        }.value
        let data = try #require(response)
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(Set(object.keys) == ["globalOutput", "installedModels", "modes"])
        PowerModeAgentPort.shared.configure(enabled: false)
        #expect(CFMessagePortCreateRemote(nil, name as CFString) == nil)
    }

    @Test func scopedCreateAndUpdate() throws {
        let create = try PowerModeAgent.decode(
            Data(
                #"{"action":"create","name":"Code","apps":["com.apple.dt.Xcode"],"tokenEfficiency":true,"output":"instantRefine"}"#
                    .utf8))
        var mode = try PowerModeAgent.proposal(create, existing: nil, installed: [])
        #expect(mode.tokenEfficiency && mode.outputMode == .instantRefine)
        #expect(mode.contextAwareness == false && mode.selectedAIProvider == AIProvider.localLLM.rawValue)
        mode.selectedLanguage = "he"
        let change = PowerModeAgent.Request(action: .update, id: mode.id, enabled: false)
        let edited = try PowerModeAgent.proposal(change, existing: mode, installed: [])
        #expect(
            !edited.isEnabled && edited.selectedLanguage == "he"
                && edited.appConfigs?.first?.bundleIdentifier == "com.apple.dt.Xcode")
        #expect(throws: PowerModeAgent.Failure.unknownMode) {
            try PowerModeAgent.proposal(change, existing: nil, installed: [])
        }
    }

    @Test func editsIndividualTriggersWithoutLosingOtherSettings() throws {
        let editor = AppConfig(bundleIdentifier: "com.example.Editor", appName: "My Editor")
        let site = URLConfig(url: "https://www.Example.com/docs/")
        let privateSite = URLConfig(url: "https://example.com/?token=private")
        let mode = PowerModeConfig(
            name: "Code", emoji: "C", appConfigs: [editor],
            urlConfigs: [site, privateSite], selectedLanguage: "he")
        let data = Data(
            #"{"action":"update","id":"\#(mode.id)","addApps":["com.apple.dt.Xcode"],"addWebsites":["https://www.GitHub.com/Arcusis/"]}"#
                .utf8)
        let added = try PowerModeAgent.proposal(PowerModeAgent.decode(data), existing: mode, installed: [])
        #expect(added.appConfigs?.first == editor)
        #expect(added.urlConfigs?.first == site)
        #expect(added.selectedLanguage == "he")
        #expect(PowerModeAgent.Summary(added).websites == ["example.com/docs", "github.com/arcusis"])
        #expect(PowerModeManager.configuration(forApp: "com.apple.dt.Xcode", in: [added])?.id == mode.id)
        #expect(
            PowerModeManager.configuration(forURL: "https://github.com/Arcusis/Zerm?tab=code", in: [added])?.id
                == mode.id)
        for wrong in [
            "https://notgithub.com/arcusis", "https://github.com/arcusis2",
            "https://other.org/?next=github.com/arcusis",
        ] {
            #expect(PowerModeManager.configuration(forURL: wrong, in: [added]) == nil)
        }
        let edit = PowerModeAgent.Request(
            action: .update, id: mode.id, removeApps: ["com.apple.dt.Xcode"],
            removeWebsites: ["github.com/arcusis"])
        let removed = try PowerModeAgent.proposal(edit, existing: added, installed: [])
        #expect(removed.appConfigs == [editor])
        #expect(removed.urlConfigs == [site, privateSite])
        #expect(throws: PowerModeAgent.Failure.triggerNotFound) {
            try PowerModeAgent.proposal(edit, existing: removed, installed: [])
        }
    }

    @MainActor @Test func triggerEditsPersistInDevelopmentDomain() throws {
        guard Bundle.main.bundleIdentifier?.hasSuffix(".dev") == true else { return }
        let manager = PowerModeManager.shared
        let mode = PowerModeConfig(name: UUID().uuidString, emoji: "C")
        let host = "test-\(UUID().uuidString.lowercased()).example.org"
        manager.addConfiguration(mode)
        defer { manager.removeConfiguration(with: mode.id) }
        let add = PowerModeAgent.Request(
            action: .update, id: mode.id, addApps: ["org.example.BridgeTest"], addWebsites: [host])
        let updated = try PowerModeAgent.proposal(add, existing: mode, installed: [])
        let validator = PowerModeValidator(powerModeManager: manager)
        #expect(validator.validateForSave(config: updated, mode: .edit(mode)).isEmpty)
        manager.updateConfiguration(updated)
        let data = try #require(UserDefaults.standard.data(forKey: PowerModeManager.configKey))
        let saved = try JSONDecoder().decode([PowerModeConfig].self, from: data)
        #expect(PowerModeManager.configuration(forURL: host, in: saved)?.id == mode.id)
        #expect(PowerModeManager.configuration(forApp: "org.example.BridgeTest", in: saved)?.id == mode.id)
        let remove = PowerModeAgent.Request(
            action: .update, id: mode.id, removeApps: ["org.example.BridgeTest"], removeWebsites: [host])
        manager.updateConfiguration(try PowerModeAgent.proposal(remove, existing: updated, installed: []))
        #expect(manager.getConfigurationForURL(host) == nil)
        #expect(manager.getConfigurationForApp("org.example.BridgeTest") == nil)
    }

    @Test func refusesConflictingEditsAndSensitiveWebsites() {
        for bad in [
            "*", "https://user:pass@example.com", "file:///tmp", "https://example.org/?key=secret",
            "https://example.org/#secret", "bad host", "www.com", "https://example.org:99999",
        ] {
            #expect(URLConfig.website(bad) == nil)
        }
        let mode = PowerModeConfig(name: "Code", emoji: "C")
        let edit = PowerModeAgent.Request(
            action: .update, id: mode.id, addWebsites: ["www.github.com"],
            removeWebsites: ["https://github.com/"])
        #expect(throws: PowerModeAgent.Failure.conflictingTriggers) {
            try PowerModeAgent.proposal(edit, existing: mode, installed: [])
        }
    }

    @Test func rejectsUnsupportedAndSensitiveChanges() {
        for input in [
            #"{"action":"delete"}"#, #"{"action":"update"}"#, #"{"action":"list","id":null}"#,
            #"{"action":"create","autoSendKey":"enter"}"#, #"{"action":"create","contextAwareness":true}"#,
            #"{"action":"create","apiKey":"fake"}"#, String(repeating: "x", count: 8193),
        ] {
            #expect(throws: PowerModeAgent.Failure.invalidRequest) { try PowerModeAgent.decode(Data(input.utf8)) }
        }
        let invalid = PowerModeAgent.Request(action: .create, name: "Code", apps: ["*"])
        #expect(throws: PowerModeAgent.Failure.invalidApp) {
            try PowerModeAgent.proposal(invalid, existing: nil, installed: [])
        }
        let missing = PowerModeAgent.Request(action: .create, name: "Code", localModel: "absent")
        #expect(throws: PowerModeAgent.Failure.missingModel) {
            try PowerModeAgent.proposal(missing, existing: nil, installed: [])
        }
    }
}

struct RealtimeSpeechTests {
    @Test func completeAudioOnly() throws {
        var stream = OpenAIRealtimeSpeech.Stream()
        _ = try stream.receive(Data(#"{"type":"session.updated"}"#.utf8))
        #expect(stream.ready)
        _ = try stream.receive(Data(#"{"type":"response.output_audio.delta","delta":"AQI="}"#.utf8))
        _ = try stream.receive(Data(#"{"type":"response.output_audio.delta","delta":"AwQ="}"#.utf8))
        let completed = try stream.receive(Data(#"{"type":"response.done","response":{"status":"completed"}}"#.utf8))
        let audio = try #require(completed)
        #expect(audio.pcm == Data([1, 2, 3, 4]))
        #expect(audio.sampleRate == 24000 && audio.channels == 1)
    }

    @Test func malformedOrIncompleteEventsFailClosed() {
        for event in [
            #"{"type":"error"}"#, #"{"type":"response.output_audio.delta","delta":"!"}"#,
            #"{"type":"response.done","response":{"status":"incomplete"}}"#,
            #"{"type":"response.done","response":{"status":"completed"}}"#,
        ] {
            var stream = OpenAIRealtimeSpeech.Stream()
            #expect(throws: TTSError.self) { try stream.receive(Data(event.utf8)) }
        }
    }
}
