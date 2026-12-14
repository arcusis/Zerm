import AppKit
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

enum ModelFilter: CaseIterable, Identifiable {
    case recommended
    case local
    case cloud
    case custom

    var id: Self { self }

    var title: LocalizedStringKey {
        switch self {
        case .recommended: return "Recommended"
        case .local: return "Local"
        case .cloud: return "Cloud"
        case .custom: return "Custom"
        }
    }
}

enum LocalModelFilter: CaseIterable, Identifiable {
    case all
    case englishOnly
    case multilingual
    case hebrew

    var id: Self { self }

    var title: LocalizedStringKey {
        switch self {
        case .all: return "All"
        case .englishOnly: return "English only"
        case .multilingual: return "Multilingual"
        case .hebrew: return "Great in Hebrew"
        }
    }
}

struct ModelManagementView: View {
    @EnvironmentObject private var whisperModelManager: WhisperModelManager
    @EnvironmentObject private var fluidAudioModelManager: FluidAudioModelManager
    @EnvironmentObject private var sherpaOnnxModelManager: SherpaOnnxModelManager
    @EnvironmentObject private var transcriptionModelManager: TranscriptionModelManager
    @State private var customModelToEdit: CustomCloudModel?
    @StateObject private var customModelManager = CustomCloudModelManager.shared
    @EnvironmentObject private var enhancementService: AIEnhancementService
    @Environment(\.modelContext) private var modelContext
    @StateObject private var whisperPrompt = WhisperPrompt()
    @ObservedObject private var warmupCoordinator = WhisperModelWarmupCoordinator.shared

    @State private var selectedFilter: ModelFilter = .recommended
    @State private var selectedLocalFilter: LocalModelFilter = .all
    /// `nil` shows every cloud provider.
    @State private var selectedCloudProvider: ModelProvider?
    @State private var isShowingSettings = false
    @State private var appleSpeechSupportsHebrew = AppleSpeechLanguageSupport.supportsHebrew
    @State private var replacementNotice =
        UserDefaults.standard.dictionary(
            forKey: RetiredLocalTranscriptionModelMigration.replacementNoticeKey
        ) as? [String: String]
    @State private var isShowingModelCredits = false
    @State private var noticeRequest: ModelDownloadNoticeRequest?

    private let settingsPanelWidth: CGFloat = 400

    // State for the unified alert
    @State private var isShowingDeleteAlert = false
    @State private var alertTitle: LocalizedStringKey = ""
    @State private var alertMessage: LocalizedStringKey = ""
    @State private var deleteActionClosure: () -> Void = {}

    private func closeSettings() {
        withAnimation(.smooth(duration: 0.3)) {
            isShowingSettings = false
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                HStack {
                    Spacer()
                    Button("Model credits") { isShowingModelCredits = true }
                }
                if SystemArchitecture.isIntelMac {
                    intelMacWarningBanner
                } else if HardwareCapability.tier == .limited {
                    limitedMemoryBanner
                }

                if let replacementNotice {
                    replacementNoticeBanner(replacementNotice)
                }

                defaultModelSection
                languageSelectionSection
                availableModelsSection
            }
            .padding(40)
        }
        .frame(minWidth: 600, minHeight: 500)
        .background(Color(NSColor.controlBackgroundColor))
        .slidingPanel(isPresented: $isShowingSettings, width: settingsPanelWidth) {
            settingsPanelContent
        }
        .alert(isPresented: $isShowingDeleteAlert) {
            Alert(
                title: Text(alertTitle),
                message: Text(alertMessage),
                primaryButton: .destructive(Text("Delete"), action: deleteActionClosure),
                secondaryButton: .cancel()
            )
        }
        .sheet(isPresented: $isShowingModelCredits) {
            ModelCreditsView()
        }
        .sheet(item: $noticeRequest) { request in
            ModelDownloadNoticeView(
                assetID: request.assetID, modelName: request.modelName, provenance: request.provenance,
                onDownload: request.onDownload)
        }
        .task {
            appleSpeechSupportsHebrew = await AppleSpeechLanguageSupport.refresh()
        }
    }

    private var settingsPanelContent: some View {
        VStack(spacing: 0) {
            // Header
            HStack(spacing: 12) {
                Text("Model Settings")
                    .font(.headline)
                    .fontWeight(.semibold)
                    .foregroundColor(.primary)

                Spacer()

                Button(action: { closeSettings() }) {
                    Image(systemName: "xmark")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(.secondary)
                        .padding(6)
                        .background(Color.secondary.opacity(0.1))
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
                .help("Close")
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
            .background(Color(NSColor.windowBackgroundColor))
            .overlay(
                Divider().opacity(0.5), alignment: .bottom
            )

            // Content
            ModelSettingsView(whisperPrompt: whisperPrompt)
        }
    }

    // MARK: - Default model

    private var defaultModelSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 4) {
                Label("Default Model", systemImage: "pin.fill")
                    .font(.headline)
                    .foregroundColor(.accentColor)
                InfoTip(
                    String(
                        localized:
                            "The model that transcribes your speech unless a Power Mode says otherwise. Choose a different one with Set as Default on any card below."
                    ),
                    doc: .models
                )
            }
            if let current = transcriptionModelManager.currentTranscriptionModel {
                Text(verbatim: current.displayName)
                    .font(.title2)
                    .fontWeight(.bold)
                if isDownloadRequired(current) {
                    downloadRequiredRow(for: current)
                }
            } else {
                Text("No model selected")
                    .font(.title2)
                    .fontWeight(.bold)
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(CardBackground(isSelected: false))
        .cornerRadius(10)
        .accessibilityIdentifier("dictation-default-model")
    }

    /// A selected local model whose files are missing (never downloaded, replaced by a migration,
    /// or deleted from disk) fails every dictation, so it is called out here.
    private func isDownloadRequired(_ model: any TranscriptionModel) -> Bool {
        switch model.provider {
        case .whisper:
            return !whisperModelManager.availableModels.contains { $0.name == model.name }
        case .fluidAudio:
            return !fluidAudioModelManager.isFluidAudioModelDownloaded(named: model.name)
        case .sherpaOnnx:
            guard let sherpa = model as? SherpaOnnxModel else { return false }
            return !sherpaOnnxModelManager.isDownloaded(sherpa)
        default:
            return false
        }
    }

    private func isDownloading(_ model: any TranscriptionModel) -> Bool {
        if let fluidAudioModel = model as? FluidAudioModel {
            return fluidAudioModelManager.isFluidAudioModelDownloading(fluidAudioModel)
        }
        if let sherpa = model as? SherpaOnnxModel {
            return sherpaOnnxModelManager.downloadingModels.contains(sherpa.name)
        }
        return (model as? WhisperModel).map { whisperModelManager.isDownloading($0) } ?? false
    }

    private func isPaused(_ model: any TranscriptionModel) -> Bool {
        if let whisper = model as? WhisperModel { return whisperModelManager.isPaused(whisper) }
        if let fluid = model as? FluidAudioModel { return fluidAudioModelManager.isPaused(fluid) }
        if let sherpa = model as? SherpaOnnxModel { return sherpaOnnxModelManager.isPaused(sherpa) }
        return false
    }

    private func downloadRequiredRow(for model: any TranscriptionModel) -> some View {
        HStack(spacing: 10) {
            Label(
                "Download required — this model is not on this Mac yet, so dictation won't work until it is downloaded.",
                systemImage: "exclamationmark.triangle.fill"
            )
            .font(.system(size: 12, weight: .medium))
            .foregroundColor(.orange)
            .fixedSize(horizontal: false, vertical: true)

            Spacer()

            if isPaused(model) {
                Text("Paused").font(.caption).foregroundStyle(.secondary)
                Button("Resume") {
                    if let whisper = model as? WhisperModel { whisperModelManager.resumeDownload(whisper) }
                    if let fluid = model as? FluidAudioModel { fluidAudioModelManager.resumeDownload(fluid) }
                    if let sherpa = model as? SherpaOnnxModel { sherpaOnnxModelManager.resumeDownload(sherpa) }
                }
                .controlSize(.small)
                Button("Cancel") {
                    if let whisper = model as? WhisperModel { whisperModelManager.cancelDownload(whisper) }
                    if let fluid = model as? FluidAudioModel { fluidAudioModelManager.cancelDownload(fluid) }
                    if let sherpa = model as? SherpaOnnxModel { sherpaOnnxModelManager.cancelDownload(sherpa) }
                }
                .controlSize(.small)
            } else if isDownloading(model) {
                Text("Downloading…").font(.caption).foregroundStyle(.secondary)
                if let whisper = model as? WhisperModel {
                    Button("Pause") { whisperModelManager.pauseDownload(whisper) }.controlSize(.small)
                    Button("Cancel") { whisperModelManager.cancelDownload(whisper) }.controlSize(.small)
                } else if let fluid = model as? FluidAudioModel {
                    Button("Pause") { fluidAudioModelManager.pauseDownload(fluid) }.controlSize(.small)
                    Button("Cancel") { fluidAudioModelManager.cancelDownload(fluid) }.controlSize(.small)
                } else if let sherpa = model as? SherpaOnnxModel {
                    Button("Pause") { sherpaOnnxModelManager.pauseDownload(sherpa) }.controlSize(.small)
                    Button("Cancel") { sherpaOnnxModelManager.cancelDownload(sherpa) }.controlSize(.small)
                }
            } else {
                Button(action: { requestDownload(model) }) {
                    Text("Download").font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
    }

    private func download(_ model: any TranscriptionModel) {
        if let whisperModel = model as? WhisperModel {
            whisperModelManager.startDownload(whisperModel)
        } else if let fluidAudioModel = model as? FluidAudioModel {
            Task { await fluidAudioModelManager.downloadFluidAudioModel(fluidAudioModel) }
        } else if let sherpa = model as? SherpaOnnxModel {
            sherpaOnnxModelManager.startDownload(sherpa)
        }
    }

    private func requestDownload(_ model: any TranscriptionModel) {
        guard let provenance = model.provenance else { return }
        let action = { download(model) }
        if ModelDownloadNoticePolicy.requiresNotice(assetID: model.name, provenance: provenance) {
            noticeRequest = ModelDownloadNoticeRequest(
                assetID: model.name, modelName: model.displayName, provenance: provenance, onDownload: action)
        } else {
            action()
        }
    }

    private func replacementNoticeBanner(_ notice: [String: String]) -> some View {
        let retired =
            RetiredLocalTranscriptionModelMigration.retiredDisplayNames[
                notice[RetiredLocalTranscriptionModelMigration.noticeRetiredNameKey] ?? ""
            ] ?? notice[RetiredLocalTranscriptionModelMigration.noticeRetiredNameKey] ?? ""
        let replacementName = notice[RetiredLocalTranscriptionModelMigration.noticeReplacementNameKey]
        let replacement =
            transcriptionModelManager.allAvailableModels
            .first { $0.name == replacementName }?.displayName ?? replacementName ?? ""

        return HStack(spacing: 10) {
            Image(systemName: "arrow.triangle.2.circlepath")
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(.accentColor)

            Text("\(retired) is no longer offered, so your default model is now \(replacement).")
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(.primary.opacity(0.85))
                .fixedSize(horizontal: false, vertical: true)

            Spacer()

            Button(action: {
                UserDefaults.standard.removeObject(forKey: RetiredLocalTranscriptionModelMigration.replacementNoticeKey)
                withAnimation(.smooth(duration: 0.3)) {
                    replacementNotice = nil
                }
            }) {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(.secondary)
            }
            .buttonStyle(.plain)
            .help("Dismiss")
            .accessibilityLabel("Dismiss")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color.accentColor.opacity(0.08))
        .cornerRadius(8)
    }

    private var languageSelectionSection: some View {
        LanguageSelectionView(
            transcriptionModelManager: transcriptionModelManager, displayMode: .full, whisperPrompt: whisperPrompt)
    }

    // MARK: - Model lists

    private var availableModelsSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                // Modern compact pill switcher
                HStack(spacing: 12) {
                    ForEach(ModelFilter.allCases) { filter in
                        Button(action: {
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                                selectedFilter = filter
                                isShowingSettings = false
                            }
                        }) {
                            Text(filter.title)
                                .font(.system(size: 14, weight: selectedFilter == filter ? .semibold : .medium))
                                .foregroundColor(selectedFilter == filter ? .primary : .primary.opacity(0.7))
                                .padding(.horizontal, 16)
                                .padding(.vertical, 8)
                                .background(
                                    CardBackground(isSelected: selectedFilter == filter, cornerRadius: 22)
                                )
                        }
                        .buttonStyle(PlainButtonStyle())
                    }

                    InfoTip(
                        String(
                            localized:
                                "Recommended picks the best English, multilingual and Hebrew models this Mac runs comfortably. Local models run on this Mac with no network and no per-word cost. Cloud models are usually more accurate but send your audio to a provider and need an API key. Custom is for your own OpenAI-compatible endpoint."
                        ),
                        doc: .models
                    )
                }

                Spacer()

                Button(action: {
                    withAnimation(.smooth(duration: 0.3)) {
                        isShowingSettings.toggle()
                    }
                }) {
                    // A bare gear glyph gave no clue what it opened; the label does.
                    HStack(spacing: 5) {
                        Image(systemName: "gear")
                        Text("Settings")
                    }
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(isShowingSettings ? .accentColor : .primary.opacity(0.7))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(
                        CardBackground(isSelected: isShowingSettings, cornerRadius: 22)
                    )
                }
                .buttonStyle(PlainButtonStyle())
                .help("Output format, formatting, VAD and filler words")
                .accessibilityLabel("Model settings")
            }
            .padding(.bottom, 12)

            switch selectedFilter {
            case .recommended:
                recommendedList
            case .local:
                localFilterChips
                localModelSections
                importLocalModelCard
            case .cloud:
                cloudProviderChips
                modelCatalogSections(filteredCloudModels)
            case .custom:
                modelCatalogSections(transcriptionModelManager.allAvailableModels.filter { $0.provider == .custom })
                customModelSection
            }
        }
        .padding()
    }

    private func modelCards(_ models: [any TranscriptionModel]) -> some View {
        VStack(spacing: 12) {
            ForEach(models, id: \.id) { model in
                modelCard(model)
            }
        }
    }

    private func modelCatalogSections(_ models: [any TranscriptionModel]) -> some View {
        let groups = Dictionary(grouping: models, by: \.catalogCompany)
        let companies = groups.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }

        return VStack(alignment: .leading, spacing: 18) {
            ForEach(companies, id: \.self) { company in
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 8) {
                        CompanyMark(company: company, size: 25)
                        Text(verbatim: company).font(.headline)
                    }
                    .accessibilityAddTraits(.isHeader)

                    ForEach(ModelCatalogStatus.allCases, id: \.self) { status in
                        let matching = (groups[company] ?? [])
                            .filter { catalogStatus(for: $0) == status }
                            .sorted { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
                        if !matching.isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                Text(status.title)
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.tertiary)
                                modelCards(matching)
                            }
                        }
                    }
                }
            }
        }
    }

    private func catalogStatus(for model: any TranscriptionModel) -> ModelCatalogStatus {
        ModelCatalogStatus.resolve(
            isDownloaded: isModelDownloaded(model),
            isDownloading: isDownloading(model),
            isPaused: isPaused(model)
        )
    }

    private func modelCard(_ model: any TranscriptionModel) -> some View {
        let isWarming =
            (model as? WhisperModel).map { whisperModel in
                warmupCoordinator.isWarming(modelNamed: whisperModel.name)
            } ?? false

        return ModelCardView(
            model: model,
            fluidAudioModelManager: fluidAudioModelManager,
            sherpaOnnxModelManager: sherpaOnnxModelManager,
            transcriptionModelManager: transcriptionModelManager,
            isDownloaded: isModelDownloaded(model),
            isCurrent: transcriptionModelManager.currentTranscriptionModel?.name == model.name,
            downloadProgress: model.provider == .sherpaOnnx
                ? sherpaOnnxModelManager.downloadProgress : whisperModelManager.downloadProgress,
            downloadState: model.provider == .sherpaOnnx
                ? sherpaOnnxModelManager.downloadStates[model.name] : whisperModelManager.downloadStates[model.name],
            modelURL: whisperModelManager.availableModels.first { $0.name == model.name }?.url,
            isWarming: isWarming,
            downloadError: model.provider == .sherpaOnnx
                ? sherpaOnnxModelManager.downloadErrors[model.name] : whisperModelManager.downloadErrors[model.name],
            isPaused: isPaused(model),
            deleteAction: {
                if let customModel = model as? CustomCloudModel {
                    alertTitle = "Delete Custom Model"
                    alertMessage = "Are you sure you want to delete the custom model '\(customModel.displayName)'?"
                    deleteActionClosure = {
                        customModelManager.removeCustomModel(withId: customModel.id)
                        transcriptionModelManager.refreshAllAvailableModels()
                    }
                    isShowingDeleteAlert = true
                } else if let downloadedModel = whisperModelManager.availableModels.first(where: {
                    $0.name == model.name
                }) {
                    alertTitle = "Delete Model"
                    alertMessage = "Are you sure you want to delete the model '\(downloadedModel.name)'?"
                    deleteActionClosure = {
                        Task {
                            await whisperModelManager.deleteModel(downloadedModel)
                        }
                    }
                    isShowingDeleteAlert = true
                } else if let sherpa = model as? SherpaOnnxModel, sherpaOnnxModelManager.isDownloaded(sherpa) {
                    alertTitle = "Delete Model"
                    alertMessage = "Are you sure you want to delete the model '\(sherpa.displayName)'?"
                    deleteActionClosure = { try? sherpaOnnxModelManager.delete(sherpa) }
                    isShowingDeleteAlert = true
                }
            },
            setDefaultAction: {
                Task {
                    transcriptionModelManager.setDefaultTranscriptionModel(model)
                }
            },
            downloadAction: {
                if let whisperModel = model as? WhisperModel {
                    whisperModelManager.startDownload(whisperModel)
                } else if let sherpa = model as? SherpaOnnxModel {
                    sherpaOnnxModelManager.startDownload(sherpa)
                }
            },
            cancelDownloadAction: (model as? WhisperModel).map { whisperModel in
                { whisperModelManager.cancelDownload(whisperModel) }
            },
            pauseDownloadAction: (model as? WhisperModel).map { whisperModel in
                { whisperModelManager.pauseDownload(whisperModel) }
            },
            resumeDownloadAction: (model as? WhisperModel).map { whisperModel in
                { whisperModelManager.resumeDownload(whisperModel) }
            },
            editAction: model.provider == .custom
                ? { customModel in
                    customModelToEdit = customModel
                } : nil
        )
    }

    private func isModelDownloaded(_ model: any TranscriptionModel) -> Bool {
        switch model.provider {
        case .whisper:
            return whisperModelManager.availableModels.contains { $0.name == model.name }
        case .fluidAudio:
            return fluidAudioModelManager.isFluidAudioModelDownloaded(named: model.name)
        case .sherpaOnnx:
            guard let sherpa = model as? SherpaOnnxModel else { return false }
            return sherpaOnnxModelManager.isDownloaded(sherpa)
        case .nativeApple:
            return true
        default:
            return transcriptionModelManager.usableModels.contains { $0.name == model.name }
        }
    }

    // MARK: Recommended

    private var recommendedList: some View {
        let models = transcriptionModelManager.allAvailableModels
        let localPicks = HardwareCapability.RecommendationNeed.allCases.compactMap {
            HardwareCapability.recommendedLocalModel(for: $0, among: models)
        }
        var seenLocalNames = Set<String>()
        let uniqueLocalPicks = localPicks.filter { seenLocalNames.insert($0.name).inserted }
        let cloudPicks = cloudModels.filter { model in
            model.isRecommended && transcriptionModelManager.usableModels.contains { $0.name == model.name }
        }

        return VStack(alignment: .leading, spacing: 20) {
            Text("Picked for this Mac: \(HardwareCapability.summary)")
                .font(.system(size: 12))
                .foregroundColor(.secondary)
            modelCatalogSections(uniqueLocalPicks + cloudPicks)
        }
    }

    // MARK: Local

    private var localModels: [any TranscriptionModel] {
        transcriptionModelManager.allAvailableModels.filter { model in
            guard
                model.provider == .whisper || model.provider == .nativeApple || model.provider == .fluidAudio
                    || model.provider == .sherpaOnnx
            else {
                return false
            }
            switch selectedLocalFilter {
            case .all: return true
            case .englishOnly: return model.languageGroup == .englishOnly
            case .multilingual: return model.languageGroup == .multilingual
            case .hebrew: return isGreatInHebrew(model)
            }
        }
    }

    private var localModelSections: some View {
        let models = localModels
        let legacy = models.filter {
            $0.isLegacyWhisper && !isModelDownloaded($0) && !isDownloading($0) && !isPaused($0)
        }
        let hidden = Set(legacy.map(\.name))
        return VStack(alignment: .leading, spacing: 16) {
            modelCatalogSections(models.filter { !hidden.contains($0.name) })
            if !legacy.isEmpty {
                DisclosureGroup("Legacy Whisper models") {
                    modelCards(legacy).padding(.top, 10)
                }
            }
        }
    }

    @ViewBuilder
    private func localModelSection(_ title: LocalizedStringKey, models: [any TranscriptionModel]) -> some View {
        if !models.isEmpty {
            let recommendedNames = Set(
                HardwareCapability.RecommendationNeed.allCases.compactMap {
                    HardwareCapability.recommendedLocalModel(for: $0, among: models)?.name
                })
            let orderedModels = models.sorted { lhs, rhs in
                let lhsRecommended = recommendedNames.contains(lhs.name)
                let rhsRecommended = recommendedNames.contains(rhs.name)
                if lhsRecommended != rhsRecommended { return lhsRecommended }
                return lhs.name < rhs.name
            }
            VStack(alignment: .leading, spacing: 10) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.secondary)
                modelCards(orderedModels)
            }
        }
    }

    /// Apple Speech joins the Hebrew list only when this Mac's Speech framework reports Hebrew.
    private func isGreatInHebrew(_ model: any TranscriptionModel) -> Bool {
        model.isHebrewOptimized || (model.provider == .nativeApple && appleSpeechSupportsHebrew)
    }

    private var localFilterChips: some View {
        HStack(spacing: 8) {
            ForEach(LocalModelFilter.allCases) { filter in
                filterChip(filter.title, isSelected: selectedLocalFilter == filter) {
                    selectedLocalFilter = filter
                }
            }
        }
    }

    private var importLocalModelCard: some View {
        HStack(spacing: 8) {
            Button(action: { presentImportPanel() }) {
                HStack(spacing: 8) {
                    Image(systemName: "square.and.arrow.down")
                    Text("Import Local Model…")
                        .font(.system(size: 12, weight: .semibold))
                }
                .frame(maxWidth: .infinity)
                .padding(16)
                .background(CardBackground(isSelected: false))
                .cornerRadius(10)
            }
            .buttonStyle(.plain)

            InfoTip(
                String(
                    localized:
                        "Add a custom fine-tuned whisper model to use with Zerem. Select the downloaded .bin file."),
                learnMoreURL: Links.docString(.customLocalWhisperModels)
            )
            .help("Read more about custom local models")
        }
    }

    // MARK: Cloud

    private var cloudModels: [any TranscriptionModel] {
        transcriptionModelManager.allAvailableModels.filter { CloudProviderRegistry.provider(for: $0.provider) != nil }
    }

    private var filteredCloudModels: [any TranscriptionModel] {
        guard let selectedCloudProvider else { return cloudModels }
        return cloudModels.filter { $0.provider == selectedCloudProvider }
    }

    private var cloudProviderChips: some View {
        let providers = CloudProviderRegistry.allProviders.map(\.modelProvider).sorted {
            $0.companyName < $1.companyName
        }

        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                filterChip("All providers", isSelected: selectedCloudProvider == nil) {
                    selectedCloudProvider = nil
                }
                ForEach(providers, id: \.self) { provider in
                    filterChip(verbatim: provider.companyName, isSelected: selectedCloudProvider == provider) {
                        selectedCloudProvider = provider
                    }
                }
            }
            .padding(.vertical, 4)
        }
    }

    // MARK: Custom

    private var customModelSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                Image(systemName: "info.circle")
                    .font(.system(size: 12))
                Text("Only OpenAI-compatible transcription APIs are supported.")
                    .font(.system(size: 12))
            }
            .foregroundColor(.secondary)
            .padding(.bottom, 4)

            AddCustomModelCardView(
                customModelManager: customModelManager,
                onModelAdded: {
                    // Refresh the models when a new custom model is added
                    transcriptionModelManager.refreshAllAvailableModels()
                    customModelToEdit = nil  // Clear editing state
                },
                editingModel: customModelToEdit
            )
        }
    }

    // MARK: - Filter chips

    private func filterChip(_ title: LocalizedStringKey, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: { withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { action() } }) {
            chipLabel(Text(title), isSelected: isSelected)
        }
        .buttonStyle(PlainButtonStyle())
    }

    private func filterChip(verbatim title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: { withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { action() } }) {
            chipLabel(Text(verbatim: title), isSelected: isSelected, company: title)
        }
        .buttonStyle(PlainButtonStyle())
    }

    private func chipLabel(_ text: Text, isSelected: Bool, company: String? = nil) -> some View {
        HStack(spacing: 6) {
            if let company { CompanyMark(company: company, size: 18) }
            text
        }
        .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
        .foregroundColor(isSelected ? .primary : .primary.opacity(0.7))
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .background(CardBackground(isSelected: isSelected, cornerRadius: 16))
    }

    // MARK: - Banners

    private var intelMacWarningBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(.orange)

            Text("Local models don't work reliably on Intel Macs")
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(.primary.opacity(0.85))

            Spacer()

            Button(action: {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                    selectedFilter = .cloud
                }
            }) {
                HStack(spacing: 4) {
                    Text("Use Cloud")
                        .font(.system(size: 12, weight: .semibold))
                    Image(systemName: "arrow.forward")
                        .font(.system(size: 10, weight: .bold))
                }
                .foregroundColor(.orange)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Color.orange.opacity(0.12))
                .cornerRadius(6)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color.orange.opacity(0.08))
        .cornerRadius(8)
    }

    private var limitedMemoryBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "memorychip")
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(.orange)

            Text(
                "\(HardwareCapability.summary) — recommendations are tuned for this Mac; models that need more memory are marked or unavailable"
            )
            .font(.system(size: 13, weight: .medium))
            .foregroundColor(.primary.opacity(0.85))

            Spacer()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color.orange.opacity(0.08))
        .cornerRadius(8)
    }

    // MARK: - Import Panel
    private func presentImportPanel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.init(filenameExtension: "bin")!]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.resolvesAliases = true
        panel.title = String(localized: "Select a Whisper ggml .bin model")
        if panel.runModal() == .OK, let url = panel.url {
            Task { @MainActor in
                await whisperModelManager.importWhisperModel(from: url)
            }
        }
    }
}

extension ModelProvider {
    var companyName: String {
        switch self {
        case .nativeApple: return "Apple"
        case .gemini: return "Google"
        default: return rawValue
        }
    }
}

extension TranscriptionModel {
    var catalogCompany: String {
        if provider == .nativeApple { return "Apple" }
        switch provenance?.creator {
        case "NVIDIA NeMo": return "NVIDIA"
        case "Useful Sensors": return "Moonshine"
        case "Hugging Face Distil-Whisper and OpenAI": return "Hugging Face"
        default: return provenance?.creator ?? provider.companyName
        }
    }

    var isLegacyWhisper: Bool {
        provider == .whisper
            && ["ggml-large-v2", "ggml-tiny", "ggml-base", "ggml-small"].contains { name.hasPrefix($0) }
    }
}

struct CompanyMark: View {
    let company: String
    let size: CGFloat

    static func asset(for company: String) -> String {
        let aliases = [
            "Gemini": "google", "Fermion Research": "fermion", "Alpha Cephei (Vosk)": "alphacephei",
            "Hugging Face": "huggingface", "ivrit.ai": "ivrit",
        ]
        return "company-" + (aliases[company] ?? company.lowercased())
    }

    var body: some View {
        Group {
            if company == "Apple" {
                Image(systemName: "apple.logo").resizable().scaledToFit()
            } else if let image = NSImage(named: Self.asset(for: company)) {
                Image(nsImage: image).resizable().scaledToFit()
            } else {
                Image(systemName: "server.rack").resizable().scaledToFit()
            }
        }
        .foregroundStyle(.black)
        .padding(size * 0.13)
        .frame(width: size, height: size)
        .background(.white, in: RoundedRectangle(cornerRadius: size * 0.24))
        .accessibilityHidden(true)
    }
}
