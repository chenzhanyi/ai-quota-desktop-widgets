import Foundation

struct UsageReport: Sendable {
    private var modelTotals: [String: ModelUsageBreakdown] = [:]
    private var totals: [ProviderKind: DailyTokenPoint] = [:]
    private var sessionCounts: [ProviderKind: Int] = [:]
    private(set) var daily: [Date: [ProviderKind: DailyTokenPoint]] = [:]
    private(set) var sessions: [SessionRecord] = []

    init() {}

    init(events: ArraySlice<TokenEventRecord>, metadata: [SessionRangeAggregator.Key: SessionRecord],
         calendar: Calendar, formatter: DateFormatter) {
        var groups: [SessionRangeAggregator.Key: SessionRangeAggregator.Totals] = [:]
        var day = Date.distantPast
        var nextDay = Date.distantPast
        var empty = DailyTokenPoint.empty(date: day, key: "")
        for event in events {
            // Events are sorted. Calendar conversions are needed once per day.
            if event.timestamp >= nextDay {
                day = calendar.startOfDay(for: event.timestamp)
                nextDay = calendar.date(byAdding: .day, value: 1, to: day) ?? .distantFuture
                empty = .empty(date: day, key: formatter.string(from: day))
            }
            daily[day, default: [:]][event.provider, default: empty].addTokens(from: event)
            totals[event.provider, default: empty].addTokens(from: event)
            let key = SessionRangeAggregator.Key(provider: event.provider, sessionId: event.sessionId)
            groups[key, default: .init(event: event, metadata: metadata[key])].add(event)
            let modelKey = "\(event.provider.rawValue)::\(event.model)"
            modelTotals[modelKey, default: ModelUsageBreakdown(provider: event.provider, model: event.model,
                inputTokens: 0, cacheCreationTokens: 0, cacheReadTokens: 0, outputTokens: 0, requestCount: 0)].addTokens(from: event)
            if event.tokens(includeCacheRead: true) > 0 { modelTotals[modelKey]?.requestCount += 1 }
        }
        setSessions(groups.values.map { $0.finish() })
    }

    mutating func setSessions(_ records: [SessionRecord]) {
        sessions = records.sorted { a, b in
            a.lastActivityAt == b.lastActivityAt ? a.id < b.id : a.lastActivityAt > b.lastActivityAt
        }
        sessionCounts = records.reduce(into: [:]) { $0[$1.provider, default: 0] += 1 }
    }

    func sessionCount(for provider: ProviderKind?) -> Int {
        provider.map { sessionCounts[$0] ?? 0 } ?? sessions.count
    }

    func tokens(for provider: ProviderKind, includeCacheRead: Bool) -> Int64 {
        totals[provider]?.tokens(includeCacheRead: includeCacheRead) ?? 0
    }

    func providerTotals(includeCacheRead: Bool) -> [(ProviderKind, Int64)] {
        ProviderKind.aiProviders.map { ($0, tokens(for: $0, includeCacheRead: includeCacheRead)) }
    }

    func models(for provider: ProviderKind? = nil, includeCacheRead: Bool) -> [ModelUsageBreakdown] {
        modelTotals.values.filter { provider == nil || $0.provider == provider }.sorted {
            let a = $0.tokens(includeCacheRead: includeCacheRead), b = $1.tokens(includeCacheRead: includeCacheRead)
            return a == b ? $0.id < $1.id : a > b
        }
    }
}

extension DailyTokenPoint {
    static func empty(date: Date, key: String) -> Self {
        Self(dateKey: key, date: date, inputTokens: 0, cacheCreationTokens: 0, cacheReadTokens: 0, outputTokens: 0)
    }
}

/// Immutable and published in one swap. A range key changes only when its set of events changes.
final class UsageAnalytics: Sendable {
    let id = UUID()
    let createdAt: Date
    let calendar: Calendar
    let events: [TokenEventRecord]
    private let metadata: [SessionRangeAggregator.Key: SessionRecord]
    private let formatter: DateFormatter
    private let reports: [Range<Int>: UsageReport]
    let week: UsageReport
    private let weekDays: [DailyTokenPoint]
    private let heatWithCache: [String: Int64]
    private let heatWithoutCache: [String: Int64]
    private let eventlessSessions: [SessionRecord]

    convenience init(events: [TokenEventRecord] = [], sessions: [SessionRecord] = [], now: Date = Date(), calendar: Calendar = .current) {
        self.init(sorted: events.sorted { $0.timestamp < $1.timestamp }, sessions: sessions,
                  metadata: SessionRangeAggregator.metadata(sessions), now: now, calendar: calendar)
    }

    static func updated(from previous: UsageAnalytics, events: [TokenEventRecord], sessions: [SessionRecord],
                        now: Date = Date(), calendar: Calendar = .current) -> UsageAnalytics {
        let sorted = events.sorted { $0.timestamp < $1.timestamp }
        let metadata = SessionRangeAggregator.metadata(sessions)
        if previous.calendar == calendar, calendar.isDate(now, inSameDayAs: previous.createdAt),
           sorted == previous.events, metadata == previous.metadata, !previous.hasOnlyMetadata,
           lowerBound(now, sorted) == lowerBound(previous.createdAt, sorted),
           previous.cached(previous.bounds(since: now.addingTimeInterval(-86400), until: now)) != nil {
            return previous
        }
        return UsageAnalytics(sorted: sorted, sessions: sessions, metadata: metadata, now: now, calendar: calendar)
    }

    private init(sorted events: [TokenEventRecord], sessions: [SessionRecord], metadata: [SessionRangeAggregator.Key: SessionRecord],
                 now: Date, calendar: Calendar) {
        self.calendar = calendar
        createdAt = now
        self.events = events
        self.metadata = metadata
        eventlessSessions = events.isEmpty ? sessions : []
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        self.formatter = formatter

        var reports: [Range<Int>: UsageReport] = [:]
        var sevenDays = UsageReport()
        for range in SummaryTimeRange.allCases {
            let start = range.cutoff(at: now, calendar: calendar)
            let bounds = Self.lowerBound(start, events)..<Self.lowerBound(now, events)
            var report = reports[bounds] ?? UsageReport(events: events[bounds], metadata: metadata, calendar: calendar, formatter: formatter)
            if events.isEmpty {
                report.setSessions(sessions.filter { $0.lastActivityAt >= start && $0.lastActivityAt < now })
            }
            reports[bounds] = report
            if range == .days7 { sevenDays = report }
        }
        self.reports = reports
        week = sevenDays
        let today = calendar.startOfDay(for: now)
        weekDays = (-6...0).compactMap { offset in
            calendar.date(byAdding: .day, value: offset, to: today).map { .empty(date: $0, key: formatter.string(from: $0)) }
        }

        let cutoff = calendar.date(byAdding: .day, value: -365, to: today) ?? today
        var withCache: [String: Int64] = [:], withoutCache: [String: Int64] = [:]
        var nextDay = Date.distantPast, key = ""
        for event in events[Self.lowerBound(cutoff, events)..<Self.lowerBound(now, events)] {
            if event.timestamp >= nextDay {
                let day = calendar.startOfDay(for: event.timestamp)
                key = formatter.string(from: day)
                nextDay = calendar.date(byAdding: .day, value: 1, to: day) ?? .distantFuture
            }
            withCache[key, default: 0].addTokens(event.tokens(includeCacheRead: true))
            withoutCache[key, default: 0].addTokens(event.tokens(includeCacheRead: false))
        }
        heatWithCache = withCache
        heatWithoutCache = withoutCache
    }

    private static func lowerBound(_ time: Date, _ events: [TokenEventRecord]) -> Int {
        var low = 0, high = events.count
        while low < high {
            let mid = low + (high - low) / 2
            if events[mid].timestamp < time { low = mid + 1 } else { high = mid }
        }
        return low
    }

    func bounds(since start: Date, until end: Date) -> Range<Int> {
        Self.lowerBound(start, events)..<Self.lowerBound(max(start, end), events)
    }

    var hasOnlyMetadata: Bool { !eventlessSessions.isEmpty }

    func nextRollingChange(after now: Date) -> Date? {
        if hasOnlyMetadata {
            return eventlessSessions.lazy.map(\.lastActivityAt)
                .flatMap { [$0, $0.addingTimeInterval(86400)] }.filter { $0 >= now }.min()
        }
        let window = bounds(since: now.addingTimeInterval(-86400), until: now)
        let expiry = window.first.map { events[$0].timestamp.addingTimeInterval(86400) }
        let arrival = window.upperBound < events.count ? events[window.upperBound].timestamp : nil
        return [expiry, arrival].compactMap { $0 }.min()
    }

    func cached(_ bounds: Range<Int>) -> UsageReport? {
        eventlessSessions.isEmpty ? reports[bounds] : nil
    }

    func report(since start: Date, until end: Date) -> UsageReport {
        let key = bounds(since: start, until: end)
        if let ready = cached(key) { return ready }
        var report = UsageReport(events: events[key], metadata: metadata, calendar: calendar, formatter: formatter)
        if !eventlessSessions.isEmpty {
            report.setSessions(eventlessSessions.filter { $0.lastActivityAt >= start && $0.lastActivityAt < end })
        }
        return report
    }

    func weekPoints(for provider: ProviderKind) -> [DailyTokenPoint] {
        weekDays.map { week.daily[$0.date]?[provider] ?? $0 }
    }

    func todayTokens(for provider: ProviderKind, includeCacheRead: Bool) -> Int64 {
        guard let day = weekDays.last?.date else { return 0 }
        return week.daily[day]?[provider]?.tokens(includeCacheRead: includeCacheRead) ?? 0
    }

    func yearHeatmap(includeCacheRead: Bool) -> [String: Int64] { includeCacheRead ? heatWithCache : heatWithoutCache }

    func stackedSeries(_ report: UsageReport, since start: Date, until end: Date, includeCacheRead: Bool) -> [(dateKey: String, date: Date, byProvider: [ProviderKind: Int64])] {
        var result: [(String, Date, [ProviderKind: Int64])] = []
        var day = calendar.startOfDay(for: start)
        while day < end {
            let totals = report.daily[day]?.mapValues { $0.tokens(includeCacheRead: includeCacheRead) } ?? [:]
            result.append((formatter.string(from: day), day, totals))
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        return result
    }
}
