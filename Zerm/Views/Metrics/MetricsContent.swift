import SwiftData
import SwiftUI

struct MetricsContent: View {
    @AppStorage("dashboardUsageRange") private var range: UsageRange = .month
    @State private var series = UsageChartSeries.empty
    @State private var rangeTotals = UsageTotals()
    @State private var allTimeTotals = UsageTotals()
    @State private var currentStreak: Int = 0
    @State private var longestStreak: Int = 0
    @State private var isLoadingMetrics = true
    @State private var reloadTask: Task<Void, Never>?

    var body: some View {
        Group {
            if isLoadingMetrics {
                ProgressView("Loading metrics...")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if allTimeTotals.sessions == 0 && allTimeTotals.readAloudSessions == 0 {
                emptyStateView
            } else {
                GeometryReader { geometry in
                    ScrollView {
                        VStack(spacing: 16) {
                            rangePicker
                            heroSection
                            metricsSection
                            UsageTrendCharts(range: range, series: series)

                            Spacer(minLength: 20)

                            HStack {
                                Spacer()
                                footerActionsView
                            }
                        }
                        .frame(minHeight: geometry.size.height - 56)
                        .padding(.vertical, 28)
                        .padding(.horizontal, 32)
                    }
                    .background(Color(.windowBackgroundColor))
                }
            }
        }
        .task {
            reload()
        }
        .onChange(of: range) { _, _ in
            reload()
        }
        .onReceive(NotificationCenter.default.publisher(for: .usageStatsUpdated)) { _ in
            scheduleReload()
        }
        .onDisappear {
            reloadTask?.cancel()
        }
    }

    // MARK: - Loading

    /// A reload re-reads the whole store and rebuilds the series. Dictation posts
    /// `.usageStatsUpdated` per session, and Instant + Refine posts a second time when the
    /// rewrite lands, so a burst is coalesced into one rebuild instead of several.
    private func scheduleReload() {
        reloadTask?.cancel()
        reloadTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            reload()
        }
    }

    private func reload() {
        let service = UsageStatsService.shared
        let allDays = service.allDays()

        allTimeTotals = UsageStatsService.sum(allDays)

        // All Time already has every row in hand, so the window is applied in memory rather
        // than paying for a second fetch.
        let buckets = UsageSeries.buckets(for: range, days: UsageSeries.days(allDays, in: range))
        rangeTotals = UsageSeries.totals(buckets)
        // Derived once, here. The charts must not recompute any of it while the pointer is
        // moving over them.
        series = UsageChartSeries(buckets: buckets, unit: range.isMonthly ? .month : .day)

        let activeDays = Set(allDays.filter { $0.sessions > 0 }.map(\.day))
        currentStreak = UsageStatsService.currentStreak(activeDays: activeDays, today: Date())
        longestStreak = UsageStatsService.longestStreak(activeDays: activeDays)

        isLoadingMetrics = false
    }

    private var emptyStateView: some View {
        VStack(spacing: 20) {
            ZermIconTile(symbol: "waveform", size: 88)
                .accessibilityHidden(true)
            Text("No Transcriptions Yet")
                .accessibilityAddTraits(.isHeader)
                .font(.title3.weight(.semibold))
            Text("After your first dictation, you’ll see word counts and recording time here.")
                .multilineTextAlignment(.center)
                .padding(.horizontal)
                .foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.windowBackgroundColor))
    }

    // MARK: - Sections

    private var heroSection: some View {
        HStack(spacing: 20) {
            VStack(alignment: .leading, spacing: 6) {
                heroHeadline
                    .font(.title.bold())
                    .accessibilityAddTraits(.isHeader)
                Text(verbatim: heroSubtitle).font(.body)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            RiverWaveform(color: ZermBrand.mint)
                .frame(maxWidth: 120, maxHeight: 44)
        }
        .foregroundStyle(.white)
        .padding(20)
        .background(ZermBrand.deepGradient, in: RoundedRectangle(cornerRadius: 16))
    }

    /// One control above everything it scopes — the cards and both charts move together.
    private var rangePicker: some View {
        HStack {
            Picker("Time range", selection: $range) {
                ForEach(UsageRange.allCases) { option in
                    Text(option.title).tag(option)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: 360)

            Spacer()
        }
    }

    private var metricsSection: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 240), spacing: 16)], spacing: 16) {
            MetricCard(
                icon: "mic.fill",
                title: "Sessions Recorded",
                value: UsageFormatters.number(rangeTotals.sessions),
                detail: allTimeDetail(UsageFormatters.number(allTimeTotals.sessions)),
                color: .accentColor
            )

            MetricCard(
                icon: "text.alignleft",
                title: "Words Dictated",
                value: UsageFormatters.number(rangeTotals.words),
                detail: allTimeDetail(UsageFormatters.number(allTimeTotals.words)),
                color: .accentColor
            )

            MetricCard(
                icon: "speedometer",
                title: "Words Per Minute",
                value: formattedRate(rangeTotals),
                detail: allTimeDetail(formattedRate(allTimeTotals)),
                color: .accentColor
            )

            MetricCard(
                icon: "keyboard.fill",
                title: "Keystrokes Saved",
                value: UsageFormatters.number(rangeTotals.keystrokesSaved),
                detail: allTimeDetail(UsageFormatters.number(allTimeTotals.keystrokesSaved)),
                color: .teal
            )

            MetricCard(
                icon: "speaker.wave.2.fill",
                title: "Words Read Aloud",
                value: UsageFormatters.number(rangeTotals.readAloudWords),
                detail: allTimeDetail(UsageFormatters.number(allTimeTotals.readAloudWords)),
                color: .accentColor
            )

            MetricCard(
                icon: "flame.fill",
                title: "Current Streak",
                // Streaks are all-time by definition, whatever range is selected.
                value: String(localized: "usage_days \(currentStreak)"),
                detail: String(localized: "usage_longest_streak \(longestStreak)"),
                color: .orange
            )
        }
    }

    private var footerActionsView: some View {
        CopySystemInfoButton()
    }

    // MARK: - Formatting

    /// The range number on its own is ambiguous, so every card names its window and
    /// carries the lifetime figure beside it.
    private func allTimeDetail(_ lifetime: String) -> String {
        let caption = String(localized: range.caption)
        guard range != .allTime else { return caption }
        return String(localized: "\(caption) · \(lifetime) all time")
    }

    private func formattedRate(_ totals: UsageTotals) -> String {
        totals.wordsPerMinute > 0 ? UsageFormatters.decimal(totals.wordsPerMinute, fractionLength: 1) : "–"
    }

    /// One format key per range, so each language can place the figure and the period
    /// wherever its word order needs them.
    private var heroHeadline: Text {
        guard let saved = UsageFormatters.duration(rangeTotals.timeSaved, width: .wide) else {
            switch range {
            case .week: return Text("No time saved in the last 7 days")
            case .month: return Text("No time saved in the last 30 days")
            case .year: return Text("No time saved in the last 12 months")
            case .allTime: return Text("No time saved with Zerem yet")
            }
        }

        let time = Text(verbatim: saved)
            .fontWeight(.black)
            .font(.system(size: 36, design: .rounded))
            .foregroundColor(ZermBrand.lime)

        switch range {
        case .week: return Text("You saved \(time) with Zerem in the last 7 days")
        case .month: return Text("You saved \(time) with Zerem in the last 30 days")
        case .year: return Text("You saved \(time) with Zerem in the last 12 months")
        case .allTime: return Text("You saved \(time) with Zerem")
        }
    }

    private var heroSubtitle: String {
        guard rangeTotals.sessions > 0 else {
            return range == .allTime
                ? String(localized: "Your Zerem journey starts with your first recording.")
                : String(localized: "No dictation in this period.")
        }

        let words = String(localized: "usage_words \(rangeTotals.words)")
        let sessions = String(localized: "usage_across_sessions \(rangeTotals.sessions)")
        return String(localized: "Dictated \(words) \(sessions).")
    }
}

private struct CopySystemInfoButton: View {
    @State private var isCopied: Bool = false

    var body: some View {
        Button(action: {
            copySystemInfo()
        }) {
            HStack(spacing: 8) {
                Image(systemName: isCopied ? "checkmark" : "doc.on.doc")
                    .rotationEffect(.degrees(isCopied ? 360 : 0))
                    .animation(.spring(response: 0.3, dampingFraction: 0.7), value: isCopied)

                Text(isCopied ? "Copied!" : "Copy System Info")
                    .animation(.spring(response: 0.3, dampingFraction: 0.7), value: isCopied)
            }
            .font(.system(size: 13, weight: .medium))
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .metricsCardSurface(Capsule())
        }
        .buttonStyle(.plain)
        .scaleEffect(isCopied ? 1.1 : 1.0)
        .animation(.spring(response: 0.3, dampingFraction: 0.7), value: isCopied)
    }

    private func copySystemInfo() {
        SystemInfoService.shared.copySystemInfoToClipboard()

        withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) {
            isCopied = true
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) {
                isCopied = false
            }
        }
    }
}
