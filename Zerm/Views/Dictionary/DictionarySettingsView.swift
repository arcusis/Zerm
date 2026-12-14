import SwiftData
import SwiftUI

struct DictionarySettingsView: View {
    @Environment(\.modelContext) private var modelContext
    @State private var selectedSection: DictionarySection = .replacements
    @State private var isShowingSettings = false
    let whisperPrompt: WhisperPrompt

    enum DictionarySection: String, CaseIterable {
        case replacements = "Word Replacements"
        case spellings = "Vocabulary"

        var description: LocalizedStringKey {
            switch self {
            case .spellings:
                return "Add words to help Zerem recognize them properly"
            case .replacements:
                return "Automatically replace specific words/phrases with custom formatted text"
            }
        }

        var icon: String {
            switch self {
            case .spellings:
                return "character.book.closed.fill"
            case .replacements:
                return "arrow.2.squarepath"
            }
        }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                heroSection
                mainContent
            }
        }
        .frame(minWidth: 600, minHeight: 500)
        .background(Color(NSColor.controlBackgroundColor))
        .slidingPanel(isPresented: $isShowingSettings, width: 400) {
            DictionarySettingsPanel {
                withAnimation(.smooth(duration: 0.3)) {
                    isShowingSettings = false
                }
            }
        }
    }

    private var heroSection: some View {
        CompactHeroSection(
            icon: "brain.filled.head.profile",
            title: String(localized: "Dictionary Settings"),
            description: String(localized: "Enhance Zerem's transcription accuracy by teaching it your vocabulary"),
            maxDescriptionWidth: 500
        )
    }

    private var mainContent: some View {
        VStack(spacing: 40) {
            sectionSelector
            selectedSectionContent
        }
        .padding(.horizontal, 32)
        .padding(.vertical, 40)
    }

    private var sectionSelector: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack {
                HStack(spacing: 4) {
                    Text("Select Section")
                        .font(.title2)
                        .fontWeight(.semibold)

                    InfoTip(
                        String(
                            localized:
                                "Two different tools. Word Replacements rewrite text after transcription — always exact, always applied, no AI needed. Vocabulary instead tells the model which unusual names and terms to expect, so it is more likely to hear them correctly in the first place."
                        ),
                        doc: .dictionary
                    )
                }

                Spacer()

                Button {
                    withAnimation(.smooth(duration: 0.3)) {
                        isShowingSettings.toggle()
                    }
                } label: {
                    // A bare gear glyph gave no clue what it opened; the label does.
                    HStack(spacing: 4) {
                        Image(systemName: "gear")
                        Text("Settings")
                    }
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(isShowingSettings ? .accentColor : .secondary)
                }
                .buttonStyle(.plain)
                .help("Quick Add shortcut and other dictionary settings")
                .accessibilityLabel("Dictionary settings")
            }

            HStack(spacing: 20) {
                ForEach(DictionarySection.allCases, id: \.self) { section in
                    SectionCard(
                        section: section,
                        isSelected: selectedSection == section,
                        action: { selectedSection = section }
                    )
                }
            }
        }
    }

    private var selectedSectionContent: some View {
        VStack(alignment: .leading, spacing: 20) {
            switch selectedSection {
            case .spellings:
                VocabularyView(whisperPrompt: whisperPrompt)
                    .background(CardBackground(isSelected: false))
            case .replacements:
                WordReplacementView()
                    .background(CardBackground(isSelected: false))
            }
        }
    }
}

struct SectionCard: View {
    let section: DictionarySettingsView.DictionarySection
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 12) {
                Image(systemName: section.icon)
                    .font(.system(size: 28))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(isSelected ? Color.accentColor : .secondary)

                VStack(alignment: .leading, spacing: 4) {
                    Text(LocalizedStringKey(section.rawValue))
                        .font(.headline)

                    Text(section.description)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
            .background(CardBackground(isSelected: isSelected))
        }
        .buttonStyle(.plain)
    }
}
