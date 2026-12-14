import AppKit
import Foundation
import SwiftUI
import Testing

@testable import Zerm

/// Offscreen PNG renders are review artifacts, not correctness checks: they depend on the
/// runner's window server and are flaky on CI. Run them with
/// `TEST_RUNNER_ZERM_RENDER_SNAPSHOTS=1 make test` (xcodebuild forwards TEST_RUNNER_ variables).
enum RenderSnapshots {
    static var isEnabled: Bool {
        ProcessInfo.processInfo.environment["ZERM_RENDER_SNAPSHOTS"] == "1"
    }

    static let designDirectory = URL(fileURLWithPath: "/tmp/zerm-work/native-design", isDirectory: true)

    /// Draws into a window that is never ordered in, so nothing appears or takes focus.
    @MainActor
    static func write(
        _ view: some View,
        named name: String,
        size: NSSize,
        isDark: Bool,
        locale: Locale = Locale(identifier: "en")
    ) async throws {
        let isRightToLeft = locale.language.characterDirection == .rightToLeft
        let root =
            view
            .environment(\.zermPrefersOpaqueControls, true)
            .environment(\.locale, locale)
            .environment(\.layoutDirection, isRightToLeft ? .rightToLeft : .leftToRight)
            .frame(width: size.width, height: size.height)
            .background(Color(nsColor: .windowBackgroundColor))
        let window = NSWindow(
            contentRect: NSRect(origin: NSPoint(x: -3_200, y: -2_200), size: size),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
        let content = NSHostingView(rootView: root)
        window.contentView = content
        content.frame = NSRect(origin: .zero, size: size)
        content.layoutSubtreeIfNeeded()
        // Lets appearance animations settle before the single capture.
        try await Task.sleep(for: .milliseconds(1_200))

        window.displayIfNeeded()
        let bitmap = try #require(content.bitmapImageRepForCachingDisplay(in: content.bounds))
        content.cacheDisplay(in: content.bounds, to: bitmap)
        let png = try #require(bitmap.representation(using: .png, properties: [:]))
        try FileManager.default.createDirectory(at: designDirectory, withIntermediateDirectories: true)
        try png.write(to: designDirectory.appendingPathComponent("\(name).png"))
        window.close()
    }
}

@MainActor
struct DesignSystemSnapshotTests {
    @Test(.enabled(if: RenderSnapshots.isEnabled))
    func rendersCompanyMarks() async throws {
        let names = Set(TranscriptionModelRegistry.models.map(\.catalogCompany)).sorted()
        for name in names where name != "Apple" {
            #expect(NSImage(named: CompanyMark.asset(for: name)) != nil, "Missing mark for \(name)")
        }
        let grid = LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 3), spacing: 16) {
            ForEach(names, id: \.self) { name in
                HStack {
                    CompanyMark(company: name, size: 30)
                    Text(verbatim: name)
                    Spacer()
                }
            }
        }.padding()
        try await RenderSnapshots.write(grid, named: "companies", size: NSSize(width: 720, height: 450), isDark: true)
    }

    @Test(.enabled(if: RenderSnapshots.isEnabled))
    func rendersClipboardAndPowerModes() async throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
        let store = try ClipboardHistoryStore(
            directoryURL: directory, keyData: Data(repeating: 9, count: 32), defaults: defaults)
        let item = try #require(
            ClipboardItem.capture(
                representations: [
                    ClipboardRepresentation(
                        type: NSPasteboard.PasteboardType.string.rawValue,
                        data: Data("Review the dictation shortcuts before release.".utf8))
                ],
                sourceApp: ClipboardSourceApp(bundleIdentifier: "com.example.editor", name: "Example Editor")))
        let model = ClipboardHistoryPanelModel(store: store, defaults: defaults, initialItems: [item])
        model.select(item)
        model.isSidebarCollapsed = false
        model.isPreviewVisible = true
        try await RenderSnapshots.write(
            ClipboardHistoryPanelView(model: model), named: "clipboard-full",
            size: NSSize(width: 930, height: 460), isDark: false)
        model.isPreviewVisible = false
        model.isSidebarCollapsed = true
        try await RenderSnapshots.write(
            ClipboardHistoryPanelView(model: model), named: "clipboard-compact",
            size: ClipboardHistoryPanel.minimumContentSize, isDark: true, locale: Locale(identifier: "he"))
        var code = PowerModeConfig(
            name: "Code", emoji: "⌘", appConfigs: [AppConfig(bundleIdentifier: "com.apple.dt.Xcode", appName: "Xcode")],
            outputMode: .instantRefine, selectedAIProvider: "On-Device")
        code.tokenEfficiency = true
        code.contextAwareness = true
        code.selectedAIModel = "Qwen3.5 2B"
        code.autoSendKey = .commandEnter
        try await RenderSnapshots.write(
            ConfigurationRow(
                config: .constant(code), isEditing: false, powerModeManager: .shared, onEditConfig: { _ in }
            ).padding(),
            named: "power-edit", size: NSSize(width: 640, height: 180), isDark: false)
    }

    @Test(.enabled(if: RenderSnapshots.isEnabled))
    func rendersUsageCharts() async throws {
        let words = [10300, 12400, 12900, 8400, 19384, 17300, 6800]
        let rates = [178, 175, 177, 182, 178, 185, 188]
        let calendar = Calendar.current
        let buckets = try words.indices.map { i in
            let day = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 7 + i)))
            return UsageBucket(
                start: day,
                totals: UsageTotals(
                    sessions: 1, words: words[i],
                    recordedSeconds: Double(words[i] * 60) / Double(rates[i])))
        }
        let charts = UsageTrendCharts(range: .week, series: UsageChartSeries(buckets: buckets, unit: .day))
        try await RenderSnapshots.write(
            charts.padding(), named: "usage-dark", size: NSSize(width: 862, height: 540), isDark: true)
        try await RenderSnapshots.write(
            charts.padding(), named: "usage-rtl", size: NSSize(width: 455, height: 540), isDark: false,
            locale: Locale(identifier: "he"))
    }

    @Test(.enabled(if: RenderSnapshots.isEnabled))
    func rendersSharedComponents() async throws {
        let size = NSSize(width: 720, height: 620)
        try await RenderSnapshots.write(DesignGallery(), named: "components-light", size: size, isDark: false)
        try await RenderSnapshots.write(DesignGallery(), named: "components-dark", size: size, isDark: true)
        try await RenderSnapshots.write(
            DesignGallery(locale: Locale(identifier: "he")), named: "components-hebrew", size: size, isDark: false,
            locale: Locale(identifier: "he")
        )
    }

    @Test(.enabled(if: RenderSnapshots.isEnabled))
    func rendersOnboardingWelcome() async throws {
        try await RenderSnapshots.write(
            OnboardingView(hasCompletedOnboarding: .constant(false)),
            named: "onboarding", size: NSSize(width: 950, height: 900), isDark: true
        )
        try await RenderSnapshots.write(
            OnboardingView(hasCompletedOnboarding: .constant(false)),
            named: "onboarding-he", size: NSSize(width: 900, height: 780), isDark: true,
            locale: Locale(identifier: "he")
        )
    }
}

private struct DesignGallery: View {
    var locale = Locale(identifier: "en")

    /// `String(localized:)` resolves against the process language, not the injected environment.
    private func localized(_ resource: LocalizedStringResource) -> String {
        var resource = resource
        resource.locale = locale
        return String(localized: resource)
    }

    var body: some View {
        VStack(spacing: 16) {
            CompactHeroSection(
                icon: "mic",
                title: localized("Audio Input"),
                description: localized("Select the audio input device you want to use with Zerm.")
            )

            HStack(spacing: 16) {
                MetricCard(icon: "mic.fill", title: "Sessions Recorded", value: "128", detail: nil, color: .accentColor)
                MetricCard(icon: "flame.fill", title: "Current Streak", value: "7", detail: nil, color: .orange)
            }

            HStack(spacing: 16) {
                ForEach([false, true], id: \.self) { isSelected in
                    Text("Settings")
                        .frame(maxWidth: .infinity)
                        .padding(20)
                        .background(CardBackground(isSelected: isSelected, useAccentGradientWhenSelected: true))
                }
            }

            HStack(spacing: 16) {
                Button("Continue") {}
                    .zermProminentButton()
                Button {
                } label: {
                    Text("Get Started").frame(width: 160, height: 36)
                }
                .buttonStyle(ZermCapsuleButtonStyle())
                StaticVisualizer(color: ZermBrand.mint)
                    .frame(width: 184, height: 40)
                    .recorderSurface(cornerRadius: 20)
            }

            RiverWaveform()
                .frame(height: 40)
        }
        .padding(24)
    }
}
