import Foundation
import SwiftData

/// Mistral Voxtral Mini Transcribe 3 (`/v1/audio/transcriptions`). Dictionary terms go in
/// repeated `context_bias` fields; there is no prompt field. Voxtral supports 53 languages and
/// not Hebrew.
/// https://docs.mistral.ai/api/endpoint/audio/transcriptions
struct MistralProvider: CloudProvider {
    let modelProvider: ModelProvider = .mistral
    let providerKey: String = "Mistral"
    let languageCodes: [String]? = [
        "ar", "bn", "bg", "my", "ca", "zh", "cs", "da", "nl", "en", "et", "tl", "fi", "fr", "de", "el", "gu", "hi",
        "hu", "is", "id", "it", "ja", "kn", "km", "ko", "lv", "lt", "lb", "mk", "ms", "ml", "mt", "mr", "no", "or",
        "fa", "pl", "pt", "pa", "ro", "ru", "sr", "sk", "sl", "es", "sv", "ta", "te", "th", "tr", "uk", "vi",
    ]
    let includesAutoDetect: Bool = true
    let documentationURL = URL(string: "https://docs.mistral.ai/studio/audio/speech_to_text/offline_transcription")!

    static let transcribeModelName = "voxtral-mini-transcribe-3-0"
    private static let endpoint = URL(string: "https://api.mistral.ai/v1/audio/transcriptions")!

    var models: [CloudModel] {
        [
            CloudModel(
                name: Self.transcribeModelName,
                displayName: "Voxtral Mini Transcribe 3 (Mistral)",
                description: String(localized: "Voxtral supports 53 languages, excluding Hebrew"),
                provider: .mistral,
                speed: 0,
                accuracy: 0,
                isMultilingual: true,
                // Realtime uses a separate WebSocket contract. Keep batch until verified.
                supportsStreaming: false,
                supportedLanguages: LanguageDictionary.forProvider(isMultilingual: true, provider: .mistral),
                capabilities: [.vocabulary, .languageHint, .diarization],
                isRecommended: true
            )
        ]
    }

    func transcribe(_ request: CloudTranscriptionRequest) async throws -> String {
        let (data, _) = try await CloudHTTP.send(Self.makeURLRequest(request), timeout: request.timeout)
        struct Response: Decodable { let text: String }
        return try CloudHTTP.decode(Response.self, from: data).text
    }

    static func makeURLRequest(_ request: CloudTranscriptionRequest) -> URLRequest {
        var form = MultipartForm()
        form.addField("model", request.model)
        // Mistral rejects `language` together with timestamps; Zerm never requests timestamps.
        if let language = request.language {
            form.addField("language", language)
        }
        for term in CloudVocabulary.terms(request.vocabulary, limit: 100) {
            form.addField("context_bias", term)
        }
        form.addFile("file", fileName: request.fileName, mimeType: request.audioMimeType, data: request.audioData)

        var urlRequest = URLRequest(url: endpoint)
        urlRequest.httpMethod = "POST"
        urlRequest.setValue("Bearer \(request.apiKey)", forHTTPHeaderField: "Authorization")
        urlRequest.setValue(form.contentType, forHTTPHeaderField: "Content-Type")
        urlRequest.httpBody = form.data
        return urlRequest
    }

    func makeStreamingProvider(modelContext: ModelContext) -> (any StreamingTranscriptionProvider)? {
        MistralStreamingProvider()
    }

    func verifyAPIKey(_ key: String) async -> (isValid: Bool, errorMessage: String?) {
        await verifyAPIKey(key, url: URL(string: "https://api.mistral.ai/v1/models")!) {
            ["Authorization": "Bearer \($0)"]
        }
    }
}
