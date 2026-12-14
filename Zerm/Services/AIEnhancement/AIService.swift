import Foundation
import LLMkit

enum AIProvider: String, CaseIterable {
    case cerebras = "Cerebras"
    case groq = "Groq"
    case gemini = "Gemini"
    case anthropic = "Anthropic"
    case openAI = "OpenAI"
    case openRouter = "OpenRouter"
    case mistral = "Mistral"
    case elevenLabs = "ElevenLabs"
    case deepgram = "Deepgram"
    case soniox = "Soniox"
    case speechmatics = "Speechmatics"
    case ollama = "Ollama"
    case localCLI = "Local CLI"
    case localLLM = "On-Device"
    case custom = "Custom"

    var baseURL: String {
        switch self {
        case .cerebras:
            return "https://api.cerebras.ai/v1/chat/completions"
        case .groq:
            return "https://api.groq.com/openai/v1/chat/completions"
        case .gemini:
            return "https://generativelanguage.googleapis.com/v1beta/openai/chat/completions"
        case .anthropic:
            return "https://api.anthropic.com/v1/messages"
        case .openAI:
            return "https://api.openai.com/v1/chat/completions"
        case .openRouter:
            return "https://openrouter.ai/api/v1/chat/completions"
        case .mistral:
            return "https://api.mistral.ai/v1/chat/completions"
        case .elevenLabs:
            return "https://api.elevenlabs.io/v1/speech-to-text"
        case .deepgram:
            return "https://api.deepgram.com/v1/listen"
        case .soniox:
            return "https://api.soniox.com/v1"
        case .speechmatics:
            return "https://asr.api.speechmatics.com/v2"
        case .ollama:
            return UserDefaults.standard.string(forKey: "ollamaBaseURL") ?? "http://localhost:11434"
        case .localCLI:
            return ""
        case .localLLM:
            return ""
        case .custom:
            return UserDefaults.standard.string(forKey: "customProviderBaseURL") ?? ""
        }
    }

    /// Also used for saved prompt and Power Mode overrides that bypass the global picker.
    func supportedModel(_ model: String) -> String {
        switch (self, model) {
        case (.anthropic, "claude-sonnet-4-5"), (.anthropic, "claude-sonnet-4-5-20250929"):
            return "claude-sonnet-4-6"
        case (.gemini, "gemini-2.5-flash-lite"): return "gemini-3.5-flash-lite"
        case (.gemini, "gemini-2.5-flash"), (.gemini, "gemini-3.5-flash"): return "gemini-3.6-flash"
        case (.gemini, "gemini-2.5-pro"): return "gemini-3.1-pro-preview"
        default: return model
        }
    }

    var defaultModel: String {
        switch self {
        case .cerebras:
            return "gpt-oss-120b"
        case .groq:
            return "openai/gpt-oss-120b"
        case .gemini:
            return "gemini-3.5-flash-lite"
        case .anthropic:
            return "claude-sonnet-4-6"
        case .openAI:
            return "gpt-5.4"
        case .mistral:
            return "mistral-large-latest"
        case .elevenLabs:
            return "scribe_v3"
        case .deepgram:
            return "nova-3"
        case .soniox:
            return "stt-async-v6"
        case .speechmatics:
            return "speechmatics-enhanced"
        case .ollama:
            return UserDefaults.standard.string(forKey: "ollamaSelectedModel") ?? "mistral"
        case .localCLI:
            return "local-cli"
        case .localLLM:
            return LocalLLMModelManager.package(for: .enhancement).displayName
        case .custom:
            return UserDefaults.standard.string(forKey: "customProviderModel") ?? ""
        case .openRouter:
            return "openai/gpt-oss-120b"
        }
    }

    var availableModels: [String] {
        switch self {
        case .cerebras:
            return [
                "gpt-oss-120b",
                "zai-glm-4.7",
            ]
        case .groq:
            return [
                "llama-3.1-8b-instant",
                "llama-3.3-70b-versatile",
                "qwen/qwen3-32b",
                "openai/gpt-oss-120b",
                "openai/gpt-oss-20b",
            ]
        case .gemini:
            return [
                "gemini-3.6-flash",
                "gemini-3.5-flash-lite",
                "gemini-3.1-pro-preview",
                "gemini-3-flash-preview",
                "gemini-3.1-flash-lite",
            ]
        case .anthropic:
            return [
                "claude-opus-4-7",
                "claude-opus-4-6",
                "claude-sonnet-4-6",
                "claude-opus-4-5",
                "claude-haiku-4-5",
            ]
        case .openAI:
            return [
                "gpt-5.5",
                "gpt-5.4",
                "gpt-5.4-mini",
                "gpt-5.4-nano",
                "gpt-5.2",
                "gpt-4.1",
                "gpt-4.1-mini",
                "gpt-4.1-nano",
            ]
        case .mistral:
            return [
                "mistral-large-latest",
                "mistral-medium-latest",
                "mistral-small-latest",
            ]
        case .elevenLabs:
            return ["scribe_v3"]
        case .deepgram:
            return ["nova-3", "nova-3-medical"]
        case .soniox:
            return ["stt-async-v6"]
        case .speechmatics:
            return ["speechmatics-enhanced"]
        case .ollama:
            return []
        case .localCLI:
            return []
        case .localLLM:
            return LocalLLMModelManager.packages(for: .enhancement).map(\.displayName)
        case .custom:
            return []
        case .openRouter:
            return []
        }
    }

    var requiresAPIKey: Bool {
        switch self {
        case .ollama, .localCLI, .localLLM:
            return false
        default:
            return true
        }
    }

    /// Speech-to-text services that share this enum for their API keys but cannot rewrite text.
    var isTranscriptionOnly: Bool {
        switch self {
        case .elevenLabs, .deepgram, .soniox, .speechmatics:
            return true
        default:
            return false
        }
    }

    static var enhancementProviders: [AIProvider] {
        allCases.filter { !$0.isTranscriptionOnly }
    }
}

class AIService: ObservableObject {
    /// The one Ollama model selection. `OllamaSelectedModel`, the generic per-provider key, is
    /// migrated into it.
    static let ollamaModelKey = "ollamaSelectedModel"

    @Published var apiKey: String = ""
    @Published var isAPIKeyValid: Bool = false
    @Published var customBaseURL: String = UserDefaults.standard.string(forKey: "customProviderBaseURL") ?? "" {
        didSet {
            userDefaults.set(customBaseURL, forKey: "customProviderBaseURL")
        }
    }
    @Published var customModel: String = UserDefaults.standard.string(forKey: "customProviderModel") ?? "" {
        didSet {
            userDefaults.set(customModel, forKey: "customProviderModel")
        }
    }
    @Published var selectedProvider: AIProvider {
        didSet {
            userDefaults.set(selectedProvider.rawValue, forKey: "selectedAIProvider")
            if selectedProvider.requiresAPIKey {
                if let savedKey = APIKeyManager.shared.getAPIKey(forProvider: selectedProvider.rawValue) {
                    self.apiKey = savedKey
                    self.isAPIKeyValid = true
                } else {
                    self.apiKey = ""
                    self.isAPIKeyValid = false
                }
            } else {
                self.apiKey = ""
                self.isAPIKeyValid = selectedProvider == .localCLI ? localCLIService.isConfigured : true
                if selectedProvider == .ollama {
                    Task {
                        await ollamaService.checkConnection()
                        await ollamaService.refreshModels()
                    }
                }
            }
            NotificationCenter.default.post(name: .AppSettingsDidChange, object: nil)
        }
    }

    @Published private var selectedModels: [AIProvider: String] = [:]
    private let userDefaults = UserDefaults.standard
    private lazy var ollamaService = OllamaService()
    private lazy var localCLIService = LocalCLIService()

    @Published private var openRouterModels: [String] = []

    var connectedEnhancementProviders: [AIProvider] {
        AIProvider.enhancementProviders.filter { provider in
            if provider == .ollama {
                return ollamaService.isConnected
            } else if provider == .localCLI {
                return localCLIService.isConfigured
            } else if provider == .localLLM {
                return LocalLLMModelManager.isModelDownloaded(for: .enhancement)
            } else if provider.requiresAPIKey {
                return APIKeyManager.shared.hasAPIKey(forProvider: provider.rawValue)
            }
            return false
        }
    }

    var currentModel: String {
        model(for: selectedProvider)
    }

    /// The model the global settings select for `provider`, whether or not it is the selected one.
    func model(for provider: AIProvider) -> String {
        switch provider {
        case .custom:
            return customModel
        case .localLLM:
            return LocalLLMModelManager.package(for: .enhancement).displayName
        default:
            // Ollama and OpenRouter lists are fetched at runtime and may not be loaded yet.
            // `OllamaService` rewrites its key when a refresh no longer lists the saved model.
            let saved =
                provider == .ollama ? userDefaults.string(forKey: Self.ollamaModelKey) : selectedModels[provider]
            if let selectedModel = saved.map(provider.supportedModel), !selectedModel.isEmpty,
                provider == .ollama || provider == .openRouter || availableModels(for: provider).contains(selectedModel)
            {
                return selectedModel
            }
            return provider.defaultModel
        }
    }

    /// Everything needed to send an enhancement to `provider`, or why that is not possible yet.
    func endpoint(for provider: AIProvider, model: String) -> Result<EnhancementEndpoint, EnhancementUnavailableReason>
    {
        switch provider {
        case .localLLM:
            let package = LocalLLMModelManager.enhancementPackage(named: model)
            guard LocalLLMModelManager.isDownloaded(package) else {
                return .failure(.onDeviceModelMissing(modelName: package.displayName))
            }
            return .success(.onDevice(packageFileName: package.fileName))
        case .ollama:
            guard !model.isEmpty else { return .failure(.modelMissing(provider: provider)) }
            let baseURL = userDefaults.string(forKey: "ollamaBaseURL") ?? OllamaService.defaultBaseURL
            guard URL(string: baseURL) != nil else { return .failure(.endpointInvalid(provider: provider)) }
            return .success(.ollama(baseURL: baseURL, model: model))
        case .localCLI:
            guard localCLIService.isConfigured else { return .failure(.commandMissing) }
            return .success(
                .localCLI(
                    commandTemplate: localCLIService.commandTemplate,
                    timeout: localCLIService.timeoutSeconds
                ))
        default:
            guard !provider.isTranscriptionOnly else {
                return .failure(.transcriptionOnlyProvider(provider: provider))
            }
            guard let apiKey = APIKeyManager.shared.getAPIKey(forProvider: provider.rawValue), !apiKey.isEmpty else {
                return .failure(.apiKeyMissing(provider: provider))
            }
            guard !model.isEmpty else { return .failure(.modelMissing(provider: provider)) }
            if provider == .anthropic {
                return .success(.anthropic(apiKey: apiKey, model: model))
            }
            guard URL(string: provider.baseURL)?.host != nil else {
                return .failure(.endpointInvalid(provider: provider))
            }
            return .success(.openAICompatible(baseURL: provider.baseURL, apiKey: apiKey, model: model))
        }
    }

    var availableModels: [String] {
        availableModels(for: selectedProvider)
    }

    var localCLICommandTemplate: String {
        localCLIService.commandTemplate
    }

    var localCLITemplateSelection: LocalCLITemplate {
        localCLIService.selectedTemplate
    }

    var localCLITimeoutSeconds: Double {
        localCLIService.timeoutSeconds
    }

    func availableModels(for provider: AIProvider) -> [String] {
        if provider == .ollama {
            return ollamaService.availableModels.map { $0.name }
        } else if provider == .openRouter {
            return openRouterModels
        }
        return provider.availableModels
    }

    init() {
        if userDefaults.string(forKey: "selectedAIProvider") == "GROQ" {
            userDefaults.set("Groq", forKey: "selectedAIProvider")
        }

        if let savedProvider = userDefaults.string(forKey: "selectedAIProvider"),
            let provider = AIProvider(rawValue: savedProvider)
        {
            self.selectedProvider = provider
        } else {
            // Recommend the on-device model by default — no key, fully private.
            self.selectedProvider = .localLLM
        }

        if selectedProvider.requiresAPIKey {
            if let savedKey = APIKeyManager.shared.getAPIKey(forProvider: selectedProvider.rawValue) {
                self.apiKey = savedKey
                self.isAPIKeyValid = true
            }
        } else {
            self.isAPIKeyValid = selectedProvider == .localCLI ? localCLIService.isConfigured : true
        }

        loadSavedModelSelections()
        loadSavedOpenRouterModels()
    }

    private func loadSavedModelSelections() {
        for provider in AIProvider.allCases {
            if let savedModel = userDefaults.string(forKey: Self.modelKey(for: provider)), !savedModel.isEmpty {
                selectedModels[provider] = savedModel
            }
        }
    }

    private static func modelKey(for provider: AIProvider) -> String {
        provider == .ollama ? ollamaModelKey : "\(provider.rawValue)SelectedModel"
    }

    /// 2.8.5 kept the Ollama model under two keys, written by different screens, so the model
    /// shown in settings was not always the one enhancement used. `ollamaSelectedModel` — the one
    /// the Ollama picker and `OllamaService` write — wins; the per-provider copy is removed.
    static func migrateOllamaModelKey(in defaults: UserDefaults) {
        let legacyKey = "\(AIProvider.ollama.rawValue)SelectedModel"
        if defaults.string(forKey: ollamaModelKey) == nil,
            let legacy = defaults.string(forKey: legacyKey), !legacy.isEmpty
        {
            defaults.set(legacy, forKey: ollamaModelKey)
        }
        defaults.removeObject(forKey: legacyKey)
    }

    private func loadSavedOpenRouterModels() {
        if let savedModels = userDefaults.array(forKey: "openRouterModels") as? [String] {
            openRouterModels = savedModels
        }
    }

    private func saveOpenRouterModels() {
        userDefaults.set(openRouterModels, forKey: "openRouterModels")
    }

    func selectModel(_ model: String) {
        guard !model.isEmpty else { return }

        if selectedProvider == .ollama {
            updateSelectedOllamaModel(model)
        } else {
            selectedModels[selectedProvider] = model
            userDefaults.set(model, forKey: Self.modelKey(for: selectedProvider))
        }

        objectWillChange.send()
        NotificationCenter.default.post(name: .AppSettingsDidChange, object: nil)
    }

    func saveAPIKey(_ key: String, completion: @escaping (Bool, String?) -> Void) {
        guard selectedProvider.requiresAPIKey else {
            completion(true, nil)
            return
        }

        verifyAPIKey(key) { [weak self] isValid, errorMessage in
            guard let self = self else { return }
            DispatchQueue.main.async {
                if isValid {
                    self.apiKey = key
                    self.isAPIKeyValid = true
                    APIKeyManager.shared.saveAPIKey(key, forProvider: self.selectedProvider.rawValue)
                    NotificationCenter.default.post(name: .aiProviderKeyChanged, object: nil)
                } else {
                    self.isAPIKeyValid = false
                }
                completion(isValid, errorMessage)
            }
        }
    }

    /// Save the API key for the Custom provider WITHOUT running the test request.
    /// Corporate/self-hosted gateways often reject the OpenAI-compatible verification
    /// probe with 404/401 even when the key is correct (non-standard auth schemes,
    /// path routing, etc.).  This bypass lets advanced users skip the check and trust
    /// their own configuration. (VoiceInk #716)
    func saveCustomAPIKeyWithoutVerification(_ key: String) {
        guard selectedProvider == .custom else { return }
        apiKey = key
        isAPIKeyValid = true
        APIKeyManager.shared.saveAPIKey(key, forProvider: selectedProvider.rawValue)
        NotificationCenter.default.post(name: .aiProviderKeyChanged, object: nil)
    }

    func verifyAPIKey(_ key: String, completion: @escaping (Bool, String?) -> Void) {
        guard selectedProvider.requiresAPIKey else {
            completion(true, nil)
            return
        }

        Task {
            let result: (isValid: Bool, errorMessage: String?)
            switch selectedProvider {
            case .anthropic:
                result = await AnthropicLLMClient.verifyAPIKey(key)
            case .elevenLabs:
                result = await ElevenLabsClient.verifyAPIKey(key)
            case .deepgram:
                result = await DeepgramClient.verifyAPIKey(key)
            case .mistral:
                result = await MistralTranscriptionClient.verifyAPIKey(key)
            case .soniox:
                result = await SonioxClient.verifyAPIKey(key)
            case .speechmatics:
                result = await SpeechmaticsClient.verifyAPIKey(key)
            case .openRouter:
                result = await OpenRouterClient.verifyAPIKey(key)
            case .gemini:
                result = await GeminiTranscriptionClient.verifyAPIKey(key)
            default:
                guard let baseURL = URL(string: selectedProvider.baseURL) else {
                    DispatchQueue.main.async {
                        completion(false, String(localized: "Invalid or missing base URL configuration"))
                    }
                    return
                }
                result = await OpenAILLMClient.verifyAPIKey(
                    baseURL: baseURL,
                    apiKey: key,
                    model: currentModel
                )
            }
            DispatchQueue.main.async {
                completion(result.isValid, result.errorMessage)
            }
        }
    }

    func clearAPIKey() {
        guard selectedProvider.requiresAPIKey else { return }

        apiKey = ""
        isAPIKeyValid = false
        APIKeyManager.shared.deleteAPIKey(forProvider: selectedProvider.rawValue)
        NotificationCenter.default.post(name: .aiProviderKeyChanged, object: nil)
    }

    func checkOllamaConnection(completion: @escaping (Bool) -> Void) {
        Task { [weak self] in
            guard let self = self else { return }
            await self.ollamaService.checkConnection()
            let isConnected = self.ollamaService.isConnected
            DispatchQueue.main.async {
                completion(isConnected)
            }
        }
    }

    func fetchOllamaModels() async -> [OllamaModel] {
        await ollamaService.refreshModels()
        return ollamaService.availableModels
    }

    func updateOllamaBaseURL(_ newURL: String) {
        ollamaService.baseURL = newURL
        userDefaults.set(newURL, forKey: "ollamaBaseURL")
    }

    func updateSelectedOllamaModel(_ modelName: String) {
        ollamaService.selectedModel = modelName
        selectedModels[.ollama] = modelName
        userDefaults.set(modelName, forKey: Self.ollamaModelKey)
    }

    func loadLocalCLITemplate(_ template: LocalCLITemplate) {
        localCLIService.loadTemplate(template)
        refreshLocalCLIConfigurationState()
    }

    func updateLocalCLICommandTemplate(_ command: String) {
        localCLIService.commandTemplate = command
        refreshLocalCLIConfigurationState()
    }

    func updateLocalCLITimeoutSeconds(_ timeout: Double) {
        localCLIService.timeoutSeconds = timeout
        refreshLocalCLIConfigurationState()
    }

    private func refreshLocalCLIConfigurationState() {
        if selectedProvider == .localCLI {
            isAPIKeyValid = localCLIService.isConfigured
        }
        objectWillChange.send()
        NotificationCenter.default.post(name: .AppSettingsDidChange, object: nil)
    }

    func fetchOpenRouterModels() async {
        do {
            let models = try await OpenRouterClient.fetchModels()
            await MainActor.run {
                self.openRouterModels = models
                self.saveOpenRouterModels()
                if self.selectedProvider == .openRouter && self.currentModel == self.selectedProvider.defaultModel
                    && !models.isEmpty
                {
                    self.selectModel(models.first!)
                }
                self.objectWillChange.send()
            }
        } catch {
            await MainActor.run {
                self.openRouterModels = []
                self.saveOpenRouterModels()
                self.objectWillChange.send()
            }
        }
    }
}
