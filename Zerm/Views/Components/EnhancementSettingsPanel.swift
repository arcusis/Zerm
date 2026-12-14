import SwiftUI

struct EnhancementSettingsPanel: View {
    @EnvironmentObject private var enhancementService: AIEnhancementService
    @AppStorage("SkipShortEnhancement") private var isSkipShortEnhancementEnabled = true
    @AppStorage("ShortEnhancementWordThreshold") private var shortEnhancementWordThreshold = 3
    @AppStorage("EnhancementTimeoutSeconds") private var enhancementTimeoutSeconds = 15
    @AppStorage("EnhancementRetryOnTimeout") private var retryOnTimeout = false
    @State private var isShortEnhancementExpanded = false
    @State private var isHandlingToggleChange = false
    @Environment(\.layoutDirection) private var layoutDirection

    var onDismiss: () -> Void

    @AppStorage("RefineScreenContext") private var refineScreenContext = false

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack(spacing: 12) {
                Text("Enhancement Settings")
                    .font(.headline)
                    .fontWeight(.semibold)
                    .foregroundColor(.primary)

                Spacer()

                Button(action: onDismiss) {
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
            Form {
                Section {
                    Toggle(isOn: $enhancementService.useClipboardContext) {
                        HStack(spacing: 4) {
                            Text("Clipboard Context")
                            InfoTip(
                                String(
                                    localized:
                                        "Including clipboard text adds it to enhancement requests. Zerem does not save that captured text to disk, but the request can send it to your configured enhancement provider. Choose an on-device provider to keep it on your Mac."
                                ))
                        }
                    }
                    .toggleStyle(.switch)

                    Toggle(isOn: $enhancementService.useScreenCaptureContext) {
                        HStack(spacing: 4) {
                            Text("Screen Context")
                            InfoTip(
                                String(
                                    localized:
                                        "Screen text can be sent to your AI provider. Needs Screen Recording permission. Enable background screen context separately for Instant + Refine."
                                ))
                        }
                    }
                    .toggleStyle(.switch)
                    Toggle("Allow screen context in Instant + Refine", isOn: $refineScreenContext)
                    Text(
                        "When screen context is on, background refinement can send visible text to your AI provider. Choose On-Device to keep it on your Mac."
                    )
                    .font(.caption).foregroundStyle(.secondary)
                    if (enhancementService.useScreenCaptureContext || refineScreenContext)
                        && !CGPreflightScreenCaptureAccess()
                    {
                        Text("Screen Recording permission is missing. Dictation will continue without screen text.")
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Context")
                }

                Section {
                    VStack(alignment: .leading, spacing: 0) {
                        HStack {
                            Toggle(
                                isOn: Binding(
                                    get: { isSkipShortEnhancementEnabled },
                                    set: { newValue in
                                        isHandlingToggleChange = true
                                        isSkipShortEnhancementEnabled = newValue
                                        if newValue {
                                            withAnimation(.easeInOut(duration: 0.2)) {
                                                isShortEnhancementExpanded = true
                                            }
                                        } else {
                                            withAnimation(.easeInOut(duration: 0.2)) {
                                                isShortEnhancementExpanded = false
                                            }
                                        }
                                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                                            isHandlingToggleChange = false
                                        }
                                    }
                                )
                            ) {
                                HStack(spacing: 4) {
                                    Text("Skip short transcriptions")
                                    InfoTip(
                                        String(
                                            localized:
                                                "Automatically skip AI enhancement when the transcription has very few words. Short phrases like \"yes\", \"thank you\", or quick commands don't benefit from enhancement."
                                        ))
                                }
                            }
                            .toggleStyle(.switch)

                            Spacer()

                            // Mirrored in right-to-left layouts, so it turns the other way to point down.
                            Image(systemName: "chevron.forward")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(.secondary)
                                .rotationEffect(
                                    .degrees(
                                        isSkipShortEnhancementEnabled && isShortEnhancementExpanded
                                            ? (layoutDirection == .rightToLeft ? -90 : 90) : 0)
                                )
                                .opacity(isSkipShortEnhancementEnabled ? 1 : 0.4)
                        }
                        .contentShape(Rectangle())
                        .onTapGesture {
                            guard !isHandlingToggleChange else { return }
                            if isSkipShortEnhancementEnabled {
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    isShortEnhancementExpanded.toggle()
                                }
                            }
                        }

                        if isSkipShortEnhancementEnabled && isShortEnhancementExpanded {
                            Picker(selection: $shortEnhancementWordThreshold) {
                                ForEach(1...15, id: \.self) { count in
                                    Text("\(count) words").tag(count)
                                }
                            } label: {
                                HStack(spacing: 4) {
                                    Text("Minimum words")
                                    InfoTip(
                                        String(
                                            localized:
                                                "Transcripts shorter than this are pasted as-is, with no AI call — so they appear instantly and cost nothing. Raise it if short replies keep getting reworded; lower it if you want even brief phrases enhanced."
                                        ))
                                }
                            }
                            .padding(.top, 12)
                            .padding(.leading, 4)
                            .transition(.opacity.combined(with: .move(edge: .top)))
                        }
                    }
                    .animation(.easeInOut(duration: 0.2), value: isShortEnhancementExpanded)
                }

                Section {
                    Picker(selection: $enhancementTimeoutSeconds) {
                        ForEach([3, 5, 7, 10, 15, 20, 30, 40, 50, 60], id: \.self) { seconds in
                            Text("\(seconds) seconds").tag(seconds)
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text("Timeout duration")
                            InfoTip(
                                String(
                                    localized:
                                        "How long to wait for the AI provider before giving up. Keep it short for quick back-and-forth typing, where waiting is worse than a plain transcript. Allow longer for slow local models or long dictations that take a while to process."
                                ))
                        }
                    }
                    .pickerStyle(.menu)

                    Picker(selection: $retryOnTimeout) {
                        Text("Fail immediately").tag(false)
                        Text("Retry").tag(true)
                    } label: {
                        HStack(spacing: 4) {
                            Text("On timeout")
                            InfoTip(
                                String(
                                    localized:
                                        "What happens once the wait runs out. Fail immediately pastes the unenhanced transcript, so you always get your words. Retry tries again, up to three attempts — better on a flaky connection, but you wait longer before anything appears."
                                ))
                        }
                    }
                    .pickerStyle(.menu)
                } header: {
                    HStack(spacing: 4) {
                        Text("Request Timeout")
                        InfoTip(
                            String(
                                localized:
                                    "How long Enhanced output waits for the AI provider. If no response arrives in time, Zerem either pastes your original transcription or retries, up to 3 attempts. Instant + Refine uses its own short limit, because the text is already pasted."
                            ))
                    }
                }

                Section {
                    EnhancementShortcutsView()
                } header: {
                    Text("Shortcuts")
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
        }
    }
}
