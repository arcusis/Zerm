import SwiftUI

/// Fixed brand colors, shared with the Shaar and Afik family. For artwork and dark surfaces only:
/// interactive controls use the accent color, so they follow the user's system preference.
enum ZermBrand {
    static let tileDark = Color(red: 0x07 / 255, green: 0x1A / 255, blue: 0x12 / 255)
    static let evergreen = Color(red: 0x16 / 255, green: 0x38 / 255, blue: 0x2B / 255)
    static let forest = Color(red: 0x02 / 255, green: 0x67 / 255, blue: 0x48 / 255)
    static let mint = Color(red: 0x83 / 255, green: 0xF0 / 255, blue: 0xB4 / 255)
    static let lime = Color(red: 0xC8 / 255, green: 0xF7 / 255, blue: 0x36 / 255)

    static let deepGradient = LinearGradient(
        colors: [forest, evergreen, tileDark],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )
}

// MARK: - River waveform

/// One strand of the river: a wave that swells mid-stream and settles at both banks.
struct RiverStrand: Shape {
    var phase: Double
    var cycles: Double = 2.5

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let steps = 96
        for step in 0...steps {
            let progress = Double(step) / Double(steps)
            let swell = sin(progress * .pi)
            let offset = sin(progress * cycles * 2 * .pi + phase) * swell
            let point = CGPoint(
                x: rect.minX + rect.width * progress,
                y: rect.midY + rect.height / 2 * offset
            )
            if step == 0 {
                path.move(to: point)
            } else {
                path.addLine(to: point)
            }
        }
        return path
    }
}

/// Decorative and static, so it needs no Reduce Motion variant.
struct RiverWaveform: View {
    var color: Color = .accentColor

    private let strands: [(phase: Double, opacity: Double)] = [(0, 0.7), (1.4, 0.4), (2.8, 0.2)]

    var body: some View {
        ZStack {
            ForEach(strands, id: \.phase) { strand in
                RiverStrand(phase: strand.phase)
                    .stroke(color.opacity(strand.opacity), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - Surfaces

extension View {
    /// The content card surface. Opaque on purpose: a material or shadow per card is recomposited
    /// on every scroll frame, and it needs no Reduce Transparency variant.
    func zermSurface<S: InsettableShape>(_ shape: S, isSelected: Bool = false) -> some View {
        background(
            shape
                .fill(Color(nsColor: .controlBackgroundColor))
                .overlay(shape.fill(Color.accentColor.opacity(isSelected ? 0.12 : 0)))
                .overlay(
                    shape.strokeBorder(
                        isSelected ? Color.accentColor.opacity(0.7) : Color(nsColor: .separatorColor),
                        lineWidth: isSelected ? 1.5 : 1
                    )
                )
        )
    }

    func zermSurface(cornerRadius: CGFloat = 16, isSelected: Bool = false) -> some View {
        zermSurface(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous), isSelected: isSelected)
    }
}

/// The branded symbol tile used by page headers.
struct ZermIconTile: View {
    let symbol: String
    var size: CGFloat = 52

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
            .fill(ZermBrand.deepGradient)
            .frame(width: size, height: size)
            .overlay(
                Image(systemName: symbol)
                    .font(.system(size: size * 0.44, weight: .medium))
                    .foregroundStyle(ZermBrand.mint)
            )
            .accessibilityHidden(true)
    }
}

// MARK: - Glass controls

extension EnvironmentValues {
    /// Draws the opaque fallback used on older systems and with Reduce Transparency. Offscreen
    /// renders set it because view capture cannot draw Liquid Glass.
    @Entry var zermPrefersOpaqueControls = false
}

extension View {
    /// The primary action of a screen: Liquid Glass where the system has it.
    func zermProminentButton() -> some View {
        modifier(ProminentButton())
    }
}

private struct ProminentButton: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.zermPrefersOpaqueControls) private var prefersOpaque

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(macOS 26.0, *), !reduceTransparency, !prefersOpaque {
            content.buttonStyle(.glassProminent)
        } else {
            content.buttonStyle(.borderedProminent)
        }
    }
}

/// The large capsule action used by onboarding.
struct ZermCapsuleButtonStyle: ButtonStyle {
    var fill: Color = .accentColor
    var foreground: Color = .white

    func makeBody(configuration: Configuration) -> some View {
        ZermCapsuleButtonBody(configuration: configuration, fill: fill, foreground: foreground)
    }
}

private struct ZermCapsuleButtonBody: View {
    let configuration: ButtonStyle.Configuration
    let fill: Color
    let foreground: Color

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.zermPrefersOpaqueControls) private var prefersOpaque
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        surface(configuration.label.foregroundStyle(foreground))
            .contentShape(Capsule())
            .opacity(isEnabled ? 1 : 0.5)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
            .animation(
                reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.7), value: configuration.isPressed)
    }

    @ViewBuilder
    private func surface(_ label: some View) -> some View {
        if #available(macOS 26.0, *), !reduceTransparency, !prefersOpaque {
            label.glassEffect(.regular.tint(fill).interactive(), in: Capsule())
        } else {
            label.background(Capsule().fill(fill))
        }
    }
}

// MARK: - Recorder surface

extension View {
    /// The floating recorder keeps white content, so its surface stays dark in both appearances.
    func recorderSurface(cornerRadius: CGFloat) -> some View {
        modifier(RecorderSurface(cornerRadius: cornerRadius))
    }
}

private struct RecorderSurface: ViewModifier {
    let cornerRadius: CGFloat
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.zermPrefersOpaqueControls) private var prefersOpaque

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
    }

    func body(content: Content) -> some View {
        surface(content.environment(\.colorScheme, .dark))
            .clipShape(shape)
            .overlay(shape.strokeBorder(ZermBrand.mint.opacity(0.25), lineWidth: 1))
    }

    @ViewBuilder
    private func surface(_ content: some View) -> some View {
        if #available(macOS 26.0, *), !reduceTransparency, !prefersOpaque {
            content.glassEffect(.regular.tint(ZermBrand.tileDark.opacity(0.9)), in: shape)
        } else {
            content.background(ZermBrand.tileDark)
        }
    }
}
