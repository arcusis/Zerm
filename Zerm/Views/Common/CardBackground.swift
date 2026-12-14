import SwiftUI

/// The shared card background for settings and model panes.
struct CardBackground: View {
    var isSelected: Bool
    var cornerRadius: CGFloat = 16
    var useAccentGradientWhenSelected: Bool = false

    var body: some View {
        Color.clear
            .zermSurface(cornerRadius: cornerRadius, isSelected: isSelected)
            .overlay {
                if useAccentGradientWhenSelected && isSelected {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Color.accentColor.opacity(0.14), .clear],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .allowsHitTesting(false)
                }
            }
    }
}
