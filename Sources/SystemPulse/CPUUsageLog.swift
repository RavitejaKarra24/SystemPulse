import Foundation

// MARK: - Long-term CPU usage log
//
// An on-device record of which apps and processes used CPU over days or weeks,
// so a persistent consumer (or the one running while the Mac gets warm) can be
// found later. Usage is stored as "percent-seconds": Σ(share of total CPU % ×
// seconds sampled). Dividing by the seconds that were logged gives the average
// share of the whole machine while SystemPulse was running and the Mac was awake.

/// One app or process inside an hourly bucket.
struct CPUUsageEntry: Codable, Equatable, Sendable {
    var name: String
    var percentSeconds: Double = 0
    /// The part of `percentSeconds` observed while macOS reported a fair or worse thermal state.
    var warmPercentSeconds: Double = 0
    var peakPercent: Double = 0

    mutating func merge(_ other: CPUUsageEntry) {
        percentSeconds += other.percentSeconds
        warmPercentSeconds += other.warmPercentSeconds
        peakPercent = max(peakPercent, other.peakPercent)
    }
}

/// Usage aggregated over one local clock hour.
struct CPUUsageBucket: Codable, Equatable, Sendable {
    var start: Date
    var loggedSeconds: Double = 0
    /// Seconds during which the thermal state was fair, serious or critical.
    var warmSeconds: Double = 0
    /// Keyed by app bundle path, or "system" for processes outside an app bundle.
    var apps: [String: CPUUsageEntry] = [:]
    /// Keyed by executable path (falls back to the process name).
    var processes: [String: CPUUsageEntry] = [:]

    mutating func merge(_ other: CPUUsageBucket) {
        loggedSeconds += other.loggedSeconds
        warmSeconds += other.warmSeconds
        for (key, entry) in other.apps { apps[key, default: CPUUsageEntry(name: entry.name)].merge(entry) }
        for (key, entry) in other.processes {
            processes[key, default: CPUUsageEntry(name: entry.name)].merge(entry)
        }
    }

    /// Keeps the heaviest consumers so a month of history stays small on disk.
    mutating func compact(limit: Int = CPUUsageLog.entriesPerBucket) {
        apps = Self.top(apps, limit: limit)
        processes = Self.top(processes, limit: limit)
    }

    private static func top(_ entries: [String: CPUUsageEntry], limit: Int) -> [String: CPUUsageEntry] {
        guard entries.count > limit else { return entries }
        let kept = entries.sorted {
            $0.value.percentSeconds != $1.value.percentSeconds
                ? $0.value.percentSeconds > $1.value.percentSeconds : $0.key < $1.key
        }.prefix(limit)
        return Dictionary(uniqueKeysWithValues: kept.map { ($0.key, $0.value) })
    }
}

struct CPUUsageLog: Equatable, Sendable {
    enum Kind: String, CaseIterable, Sendable {
        case apps = "Apps"
        case processes = "Processes"
    }

    struct Row: Identifiable, Equatable, Sendable {
        let id: String
        let name: String
        /// Mean share of total CPU capacity across every logged second in the range.
        let averagePercent: Double
        /// Mean share of total CPU while the Mac was warm; nil when it never was.
        let warmAveragePercent: Double?
        let peakPercent: Double
    }

    struct Summary: Equatable, Sendable {
        var loggedSeconds: Double = 0
        var warmSeconds: Double = 0
        var rows: [Row] = []
        var warmFraction: Double { loggedSeconds > 0 ? warmSeconds / loggedSeconds : 0 }
    }

    static let retentionDays = 30
    static let entriesPerBucket = 40
    /// Longer gaps (sleep, a stalled pass) are not credited to anyone.
    static let maximumSampleInterval: TimeInterval = 60

    private(set) var buckets: [Date: CPUUsageBucket] = [:]
    /// Local day starts whose buckets changed since the last `takeDirtyDays()`.
    private(set) var dirtyDays: Set<Date> = []
    let calendar: Calendar

    init(calendar: Calendar = .current, buckets: [CPUUsageBucket] = []) {
        self.calendar = calendar
        for bucket in buckets { self.buckets[bucket.start, default: CPUUsageBucket(start: bucket.start)].merge(bucket) }
    }

    var isEmpty: Bool { buckets.isEmpty }
    var oldestBucketStart: Date? { buckets.keys.min() }

    func hourStart(for date: Date) -> Date {
        calendar.dateInterval(of: .hour, for: date)?.start ?? date
    }

    func dayStart(for date: Date) -> Date {
        calendar.startOfDay(for: date)
    }

    /// Credits one process pass covering `interval` seconds that ended at `timestamp`.
    /// Process CPU values are the share of the whole machine (all cores = 100%).
    mutating func record(_ groups: [ProcessGroup], interval: TimeInterval, at timestamp: Date, isWarm: Bool) {
        guard interval.isFinite, interval > 0, interval <= Self.maximumSampleInterval,
            timestamp.timeIntervalSinceReferenceDate.isFinite
        else { return }
        let start = hourStart(for: timestamp)
        var bucket = buckets[start] ?? CPUUsageBucket(start: start)
        bucket.loggedSeconds += interval
        if isWarm { bucket.warmSeconds += interval }

        for group in groups {
            var groupPercent = 0.0
            for process in group.processes {
                let percent = process.cpu
                guard percent.isFinite, percent > 0 else { continue }
                groupPercent += percent
                let key = process.executablePath.isEmpty ? process.name : process.executablePath
                Self.credit(&bucket.processes, key: key, name: process.name, percent: percent, interval, isWarm)
            }
            guard groupPercent > 0 else { continue }
            Self.credit(&bucket.apps, key: group.id, name: group.name, percent: groupPercent, interval, isWarm)
        }

        // Compact the previous hour once it is finished instead of on every pass.
        if buckets[start] == nil, let previous = buckets.keys.filter({ $0 < start }).max() {
            buckets[previous]?.compact()
            dirtyDays.insert(dayStart(for: previous))
        }
        buckets[start] = bucket
        dirtyDays.insert(dayStart(for: start))
    }

    private static func credit(
        _ entries: inout [String: CPUUsageEntry], key: String, name: String, percent: Double,
        _ interval: TimeInterval, _ isWarm: Bool
    ) {
        var entry = entries[key] ?? CPUUsageEntry(name: name)
        entry.name = name
        entry.percentSeconds += percent * interval
        if isWarm { entry.warmPercentSeconds += percent * interval }
        entry.peakPercent = max(entry.peakPercent, percent)
        entries[key] = entry
    }

    /// Adds buckets loaded from disk to any recorded since launch.
    mutating func merge(_ loaded: [CPUUsageBucket]) {
        for bucket in loaded { buckets[bucket.start, default: CPUUsageBucket(start: bucket.start)].merge(bucket) }
    }

    /// Drops buckets older than the retention window. Returns the affected day starts.
    @discardableResult
    mutating func prune(now: Date) -> Set<Date> {
        guard let cutoff = calendar.date(byAdding: .day, value: -Self.retentionDays, to: dayStart(for: now)) else {
            return []
        }
        let expired = buckets.keys.filter { $0 < cutoff }
        for key in expired { buckets[key] = nil }
        return Set(expired.map(dayStart(for:)))
    }

    mutating func removeAll() {
        dirtyDays.formUnion(buckets.keys.map(dayStart(for:)))
        buckets.removeAll()
    }

    /// Hands the changed days to the persistence layer and marks them clean.
    mutating func takeDirtyDays() -> [Date: [CPUUsageBucket]] {
        var result: [Date: [CPUUsageBucket]] = [:]
        for day in dirtyDays { result[day] = [] }
        for bucket in buckets.values {
            let day = dayStart(for: bucket.start)
            if dirtyDays.contains(day) { result[day, default: []].append(bucket) }
        }
        dirtyDays.removeAll()
        return result.mapValues { $0.sorted { $0.start < $1.start } }
    }

    /// Ranks consumers by their average share of total CPU since `start`.
    func summary(_ kind: Kind, since start: Date, limit: Int = 12) -> Summary {
        var summary = Summary()
        var totals: [String: CPUUsageEntry] = [:]
        let firstHour = hourStart(for: start)
        for bucket in buckets.values where bucket.start >= firstHour {
            summary.loggedSeconds += bucket.loggedSeconds
            summary.warmSeconds += bucket.warmSeconds
            for (key, entry) in kind == .apps ? bucket.apps : bucket.processes {
                totals[key, default: CPUUsageEntry(name: entry.name)].merge(entry)
            }
        }
        guard summary.loggedSeconds > 0 else { return summary }
        summary.rows = totals.map { key, entry in
            Row(
                id: key, name: entry.name,
                averagePercent: entry.percentSeconds / summary.loggedSeconds,
                warmAveragePercent: summary.warmSeconds > 0 ? entry.warmPercentSeconds / summary.warmSeconds : nil,
                peakPercent: entry.peakPercent)
        }
        .sorted { $0.averagePercent != $1.averagePercent ? $0.averagePercent > $1.averagePercent : $0.id < $1.id }
        .prefix(limit).map { $0 }
        return summary
    }

    // MARK: CSV

    /// One row per app/process per hour, oldest first, for spreadsheet analysis.
    func csv() -> String {
        let hourFormatter = ISO8601DateFormatter()
        hourFormatter.timeZone = calendar.timeZone
        hourFormatter.formatOptions = [.withInternetDateTime]
        var lines = [
            [
                "hour_start", "kind", "name", "identifier", "avg_cpu_percent_of_total",
                "peak_cpu_percent_of_total", "avg_cpu_percent_while_warm", "logged_seconds", "warm_seconds",
            ].joined(separator: ",")
        ]
        for bucket in buckets.values.sorted(by: { $0.start < $1.start }) where bucket.loggedSeconds > 0 {
            let hour = hourFormatter.string(from: bucket.start)
            for (kind, entries) in [("app", bucket.apps), ("process", bucket.processes)] {
                for (key, entry) in entries.sorted(by: { $0.value.percentSeconds > $1.value.percentSeconds }) {
                    let warm =
                        bucket.warmSeconds > 0 ? Self.number(entry.warmPercentSeconds / bucket.warmSeconds) : ""
                    lines.append(
                        [
                            hour, kind, Self.csvField(entry.name), Self.csvField(key),
                            Self.number(entry.percentSeconds / bucket.loggedSeconds), Self.number(entry.peakPercent),
                            warm, Self.number(bucket.loggedSeconds), Self.number(bucket.warmSeconds),
                        ].joined(separator: ","))
                }
            }
        }
        return lines.joined(separator: "\r\n") + "\r\n"
    }

    private static func number(_ value: Double) -> String {
        String(format: "%.3f", value.isFinite ? value : 0)
    }

    static func csvField(_ raw: String) -> String {
        // Neutralize spreadsheet formulas; process names come from other software.
        var field = raw
        if let first = field.first, "=+-@\t\r".contains(first) { field = "'" + field }
        guard field.contains(",") || field.contains("\"") || field.contains("\r") || field.contains("\n") else {
            return field
        }
        return "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}
