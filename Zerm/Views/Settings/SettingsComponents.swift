import SwiftUI

// MARK: - Expandable Settings Row (entire row clickable)

struct ExpandableSettingsRow<Content: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.layoutDirection) private var layoutDirection
    @Binding var isExpanded: Bool
    @Binding var isEnabled: Bool
    let label: String
    var infoMessage: String? = nil
    var infoURL: String? = nil
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Toggle(isOn: $isEnabled) {
                    HStack(spacing: 4) {
                        Text(verbatim: label)
                        if let message = infoMessage {
                            if let url = infoURL {
                                InfoTip(message, learnMoreURL: url)
                            } else {
                                InfoTip(message)
                            }
                        }
                    }
                }

                Spacer()

                Button(action: toggleExpanded) {
                    Image(systemName: "chevron.forward")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(.secondary)
                        // The forward chevron points left in right-to-left layouts, so it turns the other way to point down.
                        .rotationEffect(
                            .degrees(isEnabled && isExpanded ? (layoutDirection == .rightToLeft ? -90 : 90) : 0))
                }
                .buttonStyle(.plain)
                .disabled(!isEnabled)
                .help(isExpanded ? "Collapse" : "Expand")
                .accessibilityLabel(isExpanded ? "Collapse options" : "Expand options")
                .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
            }

            if isEnabled && isExpanded {
                VStack(alignment: .leading, spacing: 8) {
                    content()
                }
                .padding(.top, 12)
                .padding(.leading, 4)
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top)))
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: isExpanded)
        .onChange(of: isEnabled) { _, newValue in
            if newValue {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                    isExpanded = true
                }
            } else {
                isExpanded = false
            }
        }
    }

    private func toggleExpanded() {
        guard isEnabled else { return }
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
            isExpanded.toggle()
        }
    }
}

// MARK: - Power Mode Section

struct PowerModeSection: View {
    @ObservedObject private var powerModeManager = PowerModeManager.shared
    @AppStorage("powerModeUIFlag") private var powerModeUIFlag = false
    @State private var showDisableAlert = false

    // A Power Mode no longer changes global settings, so there are no preferences to persist
    // or revert after a recording.
    var body: some View {
        Section {
            Toggle(isOn: toggleBinding) {
                HStack(spacing: 4) {
                    Text("Power Mode")
                    InfoTip(
                        String(localized: "Apply custom settings based on active app or website."),
                        learnMoreURL: Links.docString(.powerMode)
                    )
                }
            }
            .toggleStyle(.switch)
        } header: {
            Text("Power Mode")
        } footer: {
            Text("Apply app-specific settings when a matching app or website is active.")
        }
        .alert("Power Mode Still Active", isPresented: $showDisableAlert) {
            Button("Got it", role: .cancel) {}
        } message: {
            Text("Disable or remove your Power Modes first.")
        }
    }

    private var toggleBinding: Binding<Bool> {
        Binding(
            get: { powerModeUIFlag },
            set: { newValue in
                if newValue {
                    powerModeUIFlag = true
                } else if powerModeManager.configurations.allSatisfy({ !$0.isEnabled }) {
                    powerModeUIFlag = false
                } else {
                    showDisableAlert = true
                }
            }
        )
    }
}

// MARK: - Experimental Section

struct ExperimentalSection: View {
    @AppStorage("UseVoiceProcessingIO") private var useVoiceProcessingIO = false

    var body: some View {
        Section {
            Toggle(isOn: $useVoiceProcessingIO) {
                HStack(spacing: 4) {
                    Text("Echo Cancel / AGC")
                    InfoTip(
                        String(
                            localized:
                                "Uses VoiceProcessingIO for acoustic echo cancellation and automatic gain control. Helpful in noisy rooms or when speakers are on. Restart recording after changing."
                        ))
                }
            }
        } header: {
            Text("Experimental")
        } footer: {
            Text("Test alternate audio processing behavior for difficult recording environments.")
        }
    }
}

// MARK: - Text Extension

extension Text {
    func settingsDescription() -> some View {
        self
            .font(.system(size: 12))
            .foregroundColor(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}
