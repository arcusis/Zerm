import Foundation

/// Everything the usage charts need that is a pure function of their buckets.
///
/// Chart selection follows the pointer, so anything the view derives inside its own body is
/// derived again every time the cursor moves — and the rate series, the peak bucket and the
/// nearest-bucket lookup are all O(n). Worse, the old nearest-bucket search was read from
/// inside the mark builders, making it O(n) per plotted element. Deriving it all once, when
/// the buckets themselves change, is what keeps the dashboard smooth under a fast scroll.
struct UsageChartSeries: Equatable {
    let buckets: [UsageBucket]
    let ratePoints: [RatePoint]
    /// `nil` when nothing was dictated in the window, so no peak is worth labelling.
    let peakBucketID: Date?
    let xDomain: ClosedRange<Date>

    let centers: [Date]
    let wordTicks: [Double]
    let rateTicks: [Double]
    let labelDates: [Date]
    private let indexByStart: [Date: Int]

    /// A dictation rate only exists for buckets that actually recorded audio.
    struct RatePoint: Identifiable, Equatable {
        let start: Date
        let wordsPerMinute: Double
        /// Each unbroken run is its own series, so the line stops at a gap instead of drawing
        /// straight through days the user never opened Zerm.
        let run: Int
        let isIsolated: Bool
        var isLast: Bool = false

        var id: Date { start }
    }

    static let empty = UsageChartSeries(buckets: [], unit: .day)

    init(buckets: [UsageBucket], unit: Calendar.Component, calendar: Calendar = .current) {
        self.buckets = buckets
        let rates = Self.ratePoints(in: buckets)
        self.ratePoints = rates
        let centers = buckets.map { bucket in
            let end = calendar.date(byAdding: unit, value: 1, to: bucket.start) ?? bucket.start
            return bucket.start.addingTimeInterval(end.timeIntervalSince(bucket.start) / 2)
        }
        self.centers = centers
        // Label every day in a week. Space longer ranges evenly, including both ends.
        let count = min(centers.count, centers.count <= 7 ? 7 : 6)
        self.labelDates = (0..<count).map { centers[$0 * (centers.count - 1) / max(count - 1, 1)] }
        let speeds = rates.map(\.wordsPerMinute)
        self.rateTicks = Self.ticks(low: speeds.min() ?? 0, high: speeds.max() ?? 0, isRate: true)
        self.indexByStart = Dictionary(
            uniqueKeysWithValues: buckets.enumerated().map { ($1.start, $0) }
        )

        let peak = buckets.max { $0.totals.words < $1.totals.words }
        self.wordTicks = Self.ticks(low: 0, high: Double(peak?.totals.words ?? 0), isRate: false)
        self.peakBucketID = (peak?.totals.words ?? 0) > 0 ? peak?.id : nil

        // Both charts are pinned to the same window so the two plots line up even when the
        // rate series has fewer points than the bars.
        if let first = buckets.first?.start, let last = buckets.last?.start {
            let end = calendar.date(byAdding: unit, value: 1, to: last) ?? last
            self.xDomain = first...max(first, end)
        } else {
            let today = calendar.startOfDay(for: Date())
            self.xDomain = today...today
        }
    }

    var isEmpty: Bool { buckets.isEmpty }

    var hasRateSeries: Bool { !ratePoints.isEmpty }

    func bucket(startingAt start: Date?) -> UsageBucket? {
        guard let start, let index = indexByStart[start] else { return nil }
        return buckets[index]
    }

    func center(for start: Date) -> Date {
        guard let index = indexByStart[start] else { return start }
        return centers[index]
    }

    // Select the whole calendar interval, including its second half.
    func start(containing date: Date) -> Date? {
        guard !buckets.isEmpty, xDomain.contains(date) else { return nil }
        var low = 0
        var high = buckets.count
        while low < high {
            let mid = (low + high) / 2
            if buckets[mid].start <= date { low = mid + 1 } else { high = mid }
        }
        return buckets[max(0, low - 1)].start
    }

    // Bars always start at zero. Give speed at least 40 WPM of context so tiny
    // fluctuations don't look like large changes. Use readable, whole-number ticks.
    private static func ticks(low: Double, high: Double, isRate: Bool) -> [Double] {
        let span = max(isRate ? 40 : 4, high - low)
        let magnitude = pow(10.0, floor(log10(span / 4)))
        let multiples: [Double] = [1, 2, 2.5, 5, 10]
        let step = ceil((multiples.first { $0 * magnitude >= span / 4 } ?? 10) * magnitude)
        let start = isRate ? max(0, floor((low + (high - low) / 2 - 2 * step) / step) * step) : 0
        let intervals = max(isRate ? 4 : 2, Int(min(5, ceil((high - start) / step))))
        return (0...intervals).map { start + Double($0) * step }
    }

    private static func ratePoints(in buckets: [UsageBucket]) -> [RatePoint] {
        var runs: [[UsageBucket]] = []
        for bucket in buckets {
            guard bucket.totals.recordedSeconds > 0 else {
                if runs.last?.isEmpty == false { runs.append([]) }
                continue
            }
            if runs.isEmpty { runs.append([]) }
            runs[runs.count - 1].append(bucket)
        }

        var points: [RatePoint] = []
        for (index, run) in runs.enumerated() where !run.isEmpty {
            for bucket in run {
                points.append(
                    RatePoint(
                        start: bucket.start,
                        wordsPerMinute: bucket.totals.wordsPerMinute,
                        run: index,
                        isIsolated: run.count == 1
                    ))
            }
        }
        if !points.isEmpty {
            points[points.count - 1].isLast = true
        }
        return points
    }
}
