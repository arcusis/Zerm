import SwiftUI

struct OnboardingView: View {
    @Binding var hasCompletedOnboarding: Bool
    @State private var showPermissions = false

    var body: some View {
        if showPermissions {
            OnboardingPermissionsView(hasCompletedOnboarding: $hasCompletedOnboarding)
        } else {
            GeometryReader { geometry in
                ZStack {
                    OnboardingBackgroundView()
                    ScrollView {
                        VStack(spacing: 32) {
                            VStack(spacing: 12) {
                                Image(nsImage: NSApplication.shared.applicationIconImage)
                                    .resizable()
                                    .frame(width: 104, height: 104)
                                    .accessibilityHidden(true)
                                Text("Welcome to Zerem")
                                    .font(.system(size: 38, weight: .bold))
                                    .multilineTextAlignment(.center)
                                    .accessibilityAddTraits(.isHeader)
                            }

                            VStack(alignment: .leading, spacing: 24) {
                                task("mic", "Dictation", "Speak to insert text at the cursor in your current app.")
                                task("speaker.wave.2", "Read Aloud", "Select a passage and hear it read back to you.")
                                task(
                                    "waveform", "Transcribe File",
                                    "Turn a recording into a transcript with speaker labels.")
                            }
                            .frame(maxWidth: 470, alignment: .leading)

                            VStack(spacing: 12) {
                                Button {
                                    showPermissions = true
                                } label: {
                                    Text("Get Started")
                                        .font(.headline)
                                        .frame(minWidth: 196, minHeight: 44)
                                }
                                .buttonStyle(
                                    ZermCapsuleButtonStyle(fill: ZermBrand.lime, foreground: ZermBrand.tileDark)
                                )
                                .keyboardShortcut(.defaultAction)
                                SkipButton(text: "Skip Tour") {
                                    hasCompletedOnboarding = true
                                }
                            }
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 36)
                        .padding(.top, 44)
                        .padding(.bottom, 108)
                        .frame(maxWidth: .infinity, minHeight: geometry.size.height)
                    }
                }
            }
        }
    }

    private func task(_ symbol: String, _ name: LocalizedStringKey, _ detail: LocalizedStringKey) -> some View {
        HStack(alignment: .top, spacing: 18) {
            Image(systemName: symbol)
                .font(.title2.weight(.medium))
                .foregroundStyle(ZermBrand.mint)
                .frame(width: 30, height: 24)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(name).font(.system(size: 18, weight: .semibold))
                Text(detail).font(.system(size: 15)).foregroundStyle(.white.opacity(0.83))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

struct SkipButton: View {
    let text: LocalizedStringKey
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(text)
                .font(.system(size: 13))
                .foregroundColor(.white.opacity(0.85))
                .frame(minHeight: 30)
        }
        .buttonStyle(.plain)
    }
}

struct OnboardingBackgroundView: View {
    var body: some View {
        ZStack(alignment: .bottom) {
            LinearGradient(
                colors: [ZermBrand.tileDark, ZermBrand.tileDark, ZermBrand.evergreen],
                startPoint: .top,
                endPoint: .bottom
            )

            RiverWaveform(color: ZermBrand.mint)
                .frame(height: 120)
                .opacity(0.35)
        }
    }
}

// MARK: - Preview
#Preview {
    OnboardingView(hasCompletedOnboarding: .constant(false))
}
