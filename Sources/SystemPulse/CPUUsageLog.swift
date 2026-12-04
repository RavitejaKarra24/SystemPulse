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
        name = other.name
        percentSeconds += other.percentSeconds
        warmPercentSeconds += other.warmPercentSeconds
        peakPercent = max(peakPercent, other.peakPercent)
    }

    var isValid: Bool {
        percentSeconds.isFinite && percentSeconds >= 0
            && warmPercentSeconds.isFinite && warmPercentSeconds >= 0
            && peakPercent.isFinite && peakPercent >= 0
    }
}

/// Usage aggregated over one UTC clock hour.
struct CPUUsageBucket: Codable, Equatable, Sendable {
    var start: Date
    var loggedSeconds: Double = 0
    /// Seconds during which the thermal state was fair, serious or critical.
    var warmSeconds: Double = 0
    /// Seconds during which a fresh thermal-state reading was actually available.
    var thermalKnownSeconds: Double = 0
    /// Keyed by app bundle path, or "system" for processes outside an app bundle.
    var apps: [String: CPUUsageEntry] = [:]
    /// Keyed by executable path (falls back to the process name).
    var processes: [String: CPUUsageEntry] = [:]

    private enum CodingKeys: String, CodingKey {
        case start, loggedSeconds, warmSeconds, thermalKnownSeconds, apps, processes
    }

    init(
        start: Date,
        loggedSeconds: Double = 0,
        warmSeconds: Double = 0,
        thermalKnownSeconds: Double = 0,
        apps: [String: CPUUsageEntry] = [:],
        processes: [String: CPUUsageEntry] = [:]
    ) {
        self.start = start
        self.loggedSeconds = loggedSeconds
        self.warmSeconds = warmSeconds
        self.thermalKnownSeconds = thermalKnownSeconds
        self.apps = apps
        self.processes = processes
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        start = try container.decode(Date.self, forKey: .start)
        loggedSeconds = try container.decodeIfPresent(Double.self, forKey: .loggedSeconds) ?? 0
        warmSeconds = try container.decodeIfPresent(Double.self, forKey: .warmSeconds) ?? 0
        thermalKnownSeconds =
            try container.decodeIfPresent(Double.self, forKey: .thermalKnownSeconds)
            ?? (warmSeconds > 0 ? loggedSeconds : loggedSeconds)
        apps = try container.decodeIfPresent([String: CPUUsageEntry].self, forKey: .apps) ?? [:]
        processes = try container.decodeIfPresent([String: CPUUsageEntry].self, forKey: .processes) ?? [:]
    }

    mutating func merge(_ other: CPUUsageBucket) {
        loggedSeconds += other.loggedSeconds
        warmSeconds += other.warmSeconds
        thermalKnownSeconds += other.thermalKnownSeconds
        for (key, entry) in other.apps {
            if var existing = apps[key] {
                existing.merge(entry)
                apps[key] = existing
            } else {
                apps[key] = entry
            }
        }
        for (key, entry) in other.processes {
            if var existing = processes[key] {
                existing.merge(entry)
                processes[key] = existing
            } else {
                processes[key] = entry
            }
        }
    }

    /// Keeps the heaviest consumers so a month of history stays small on disk.
    mutating func compact(limit: Int = CPUUsageLog.entriesPerBucket) {
        apps = Self.top(apps, limit: limit)
        processes = Self.top(processes, limit: limit)
    }

    private static func top(_ entries: [String: CPUUsageEntry], limit: Int) -> [String: CPUUsageEntry] {
        guard limit >= 0, entries.count > limit else { return entries }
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
        var thermalKnownSeconds: Double = 0
        var rows: [Row] = []
        var warmFraction: Double { loggedSeconds > 0 ? warmSeconds / loggedSeconds : 0 }
    }

    static let retentionDays = 30
    static let entriesPerBucket = 40
    static let activeBucketCompactionThreshold = entriesPerBucket * 4
    /// Longer gaps (sleep, a stalled pass) are not credited to anyone.
    static let maximumSampleInterval: TimeInterval = 60

    /// Fixed UTC calendar used for disk partitioning so timezone changes never
    /// duplicate buckets across day files or orphan files on clear/prune.
    static let utcCalendar: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        return cal
    }()

    private(set) var buckets: [Date: CPUUsageBucket] = [:]
    /// UTC day starts whose buckets changed since the last acknowledged write.
    private(set) var dirtyDays: Set<Date> = []
    /// Per-day revision increments on every mutation so failed/stale async saves never clear newer edits.
    private(set) var dayRevisions: [Date: UInt64] = [:]
    let calendar: Calendar

    init(calendar: Calendar = .autoupdatingCurrent, buckets: [CPUUsageBucket] = []) {
        self.calendar = calendar
        for bucket in buckets {
            self.buckets[bucket.start, default: CPUUsageBucket(start: bucket.start)].merge(bucket)
        }
    }

    var isEmpty: Bool { buckets.isEmpty }
    var oldestBucketStart: Date? { buckets.keys.min() }

    func hourStart(for date: Date) -> Date {
        Self.utcCalendar.dateInterval(of: .hour, for: date)?.start ?? date
    }

    func dayStart(for date: Date) -> Date {
        Self.utcCalendar.startOfDay(for: date)
    }

    /// Credits one process pass covering `interval` seconds that ended at `timestamp`.
    /// Process CPU values are the share of the whole machine (all cores = 100%).
    mutating func record(
        _ groups: [ProcessGroup], interval: TimeInterval, at timestamp: Date,
        isWarm: Bool, thermalKnown: Bool = true
    ) {
        guard interval.isFinite, interval > 0, interval <= Self.maximumSampleInterval,
            timestamp.timeIntervalSinceReferenceDate.isFinite
        else { return }

        // Combine multi-PID instances of the same executable before crediting so
        // peakPercent matches the same combined scale as averagePercent.
        var appTotals: [String: (name: String, percent: Double)] = [:]
        var processTotals: [String: (name: String, percent: Double)] = [:]
        for group in groups {
            var groupPercent = 0.0
            for process in group.processes {
                let percent = process.cpu
                guard percent.isFinite, percent > 0 else { continue }
                groupPercent += percent
                let key = process.executablePath.isEmpty ? process.name : process.executablePath
                if let existing = processTotals[key] {
                    processTotals[key] = (name: process.name, percent: existing.percent + percent)
                } else {
                    processTotals[key] = (name: process.name, percent: percent)
                }
            }
            guard groupPercent > 0 else { continue }
            if let existing = appTotals[group.id] {
                appTotals[group.id] = (name: group.name, percent: existing.percent + groupPercent)
            } else {
                appTotals[group.id] = (name: group.name, percent: groupPercent)
            }
        }

        // Split intervals that genuinely straddle an hour boundary proportionally.
        // An exact hour boundary timestamp (e.g. 10:00:00Z in deterministic fixtures)
        // stays in that hour bucket.
        let endHour = hourStart(for: timestamp)
        let intoEndHour = timestamp.timeIntervalSince(endHour)
        let slices: [(hour: Date, duration: TimeInterval)]
        if intoEndHour > 0 && interval > intoEndHour {
            let earlierDuration = interval - intoEndHour
            let earlierHour = hourStart(for: endHour.addingTimeInterval(-1))
            slices = [(earlierHour, earlierDuration), (endHour, intoEndHour)]
        } else {
            slices = [(endHour, interval)]
        }

        for (start, duration) in slices where duration > 0 {
            let isNewHour = buckets[start] == nil
            var bucket = buckets[start] ?? CPUUsageBucket(start: start)
            bucket.loggedSeconds += duration
            if thermalKnown {
                bucket.thermalKnownSeconds += duration
                if isWarm { bucket.warmSeconds += duration }
            }

            let effectiveWarm = thermalKnown && isWarm
            for (key, value) in processTotals {
                Self.credit(
                    &bucket.processes, key: key, name: value.name, percent: value.percent, duration, effectiveWarm)
            }
            for (key, value) in appTotals {
                Self.credit(&bucket.apps, key: key, name: value.name, percent: value.percent, duration, effectiveWarm)
            }

            // Guard against unbounded active-hour growth from bursty short-lived CLI processes.
            if bucket.processes.count > Self.activeBucketCompactionThreshold
                || bucket.apps.count > Self.activeBucketCompactionThreshold
            {
                bucket.compact(limit: Self.entriesPerBucket * 2)
            }

            // Compact all completed hours earlier than the new hour.
            if isNewHour {
                for olderStart in buckets.keys where olderStart < start {
                    guard var older = buckets[olderStart] else { continue }
                    let beforeApps = older.apps.count
                    let beforeProcs = older.processes.count
                    older.compact()
                    if older.apps.count != beforeApps || older.processes.count != beforeProcs {
                        buckets[olderStart] = older
                        markDirty(dayStart(for: olderStart))
                    }
                }
            }
            buckets[start] = bucket
            markDirty(dayStart(for: start))
        }
    }

    private mutating func markDirty(_ day: Date) {
        dirtyDays.insert(day)
        dayRevisions[day, default: 0] &+= 1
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

    /// Adds deduplicated buckets loaded from disk to any recorded since launch.
    mutating func merge(_ loaded: [CPUUsageBucket]) {
        for bucket in loaded {
            buckets[bucket.start, default: CPUUsageBucket(start: bucket.start)].merge(bucket)
        }
    }

    /// Marks loaded days dirty (used when migrating legacy local-timezone v1 files to UTC v2).
    mutating func markDaysDirty(_ days: Set<Date>) {
        for day in days { markDirty(day) }
    }

    /// Drops buckets older than the retention window. Returns the affected UTC day starts.
    @discardableResult
    mutating func prune(now: Date) -> Set<Date> {
        guard
            let cutoff = Self.utcCalendar.date(
                byAdding: .day, value: -Self.retentionDays, to: dayStart(for: now))
        else { return [] }
        let expired = buckets.keys.filter { $0 < cutoff }
        var affected: Set<Date> = []
        for key in expired {
            buckets[key] = nil
            let day = dayStart(for: key)
            affected.insert(day)
            markDirty(day)
        }
        return affected
    }

    mutating func removeAll() {
        for key in buckets.keys {
            markDirty(dayStart(for: key))
        }
        buckets.removeAll()
    }

    /// Snapshots dirty days and their current mutation revisions WITHOUT clearing `dirtyDays`.
    /// Call `acknowledgeSavedDays` only after disk I/O succeeds so failed writes are retried.
    func dirtyDaysSnapshot() -> (changes: [Date: [CPUUsageBucket]], revisions: [Date: UInt64]) {
        var changes: [Date: [CPUUsageBucket]] = [:]
        var revisions: [Date: UInt64] = [:]
        for day in dirtyDays {
            changes[day] = []
            revisions[day] = dayRevisions[day] ?? 0
        }
        for bucket in buckets.values {
            let day = dayStart(for: bucket.start)
            if dirtyDays.contains(day) { changes[day, default: []].append(bucket) }
        }
        return (changes.mapValues { $0.sorted { $0.start < $1.start } }, revisions)
    }

    /// Clears `dirtyDays` only for days whose revision has not advanced since the snapshot.
    mutating func acknowledgeSavedDays(_ revisions: [Date: UInt64]) {
        for (day, savedRevision) in revisions {
            if (dayRevisions[day] ?? 0) == savedRevision {
                dirtyDays.remove(day)
            }
        }
    }

    /// Hands the changed days to the persistence layer and marks them clean.
    mutating func takeDirtyDays() -> [Date: [CPUUsageBucket]] {
        let snapshot = dirtyDaysSnapshot()
        acknowledgeSavedDays(snapshot.revisions)
        return snapshot.changes
    }

    /// Ranks consumers by their average share of total CPU since `start`.
    func summary(_ kind: Kind, since start: Date, limit: Int = 12) -> Summary {
        guard limit > 0 else { return Summary() }
        var summary = Summary()
        var totals: [String: CPUUsageEntry] = [:]
        let firstHour = hourStart(for: start)
        // Iterate chronologically so renamed apps/processes deterministically show their latest name.
        for bucket in buckets.values.sorted(by: { $0.start < $1.start }) where bucket.start >= firstHour {
            summary.loggedSeconds += bucket.loggedSeconds
            summary.warmSeconds += bucket.warmSeconds
            summary.thermalKnownSeconds += bucket.thermalKnownSeconds
            for (key, entry) in kind == .apps ? bucket.apps : bucket.processes {
                if var existing = totals[key] {
                    existing.merge(entry)
                    totals[key] = existing
                } else {
                    totals[key] = entry
                }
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
    /// Note: completed hours keep up to `entriesPerBucket` (40) heaviest entries.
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
                let sortedEntries = entries.sorted {
                    $0.value.percentSeconds != $1.value.percentSeconds
                        ? $0.value.percentSeconds > $1.value.percentSeconds
                        : $0.key < $1.key
                }
                for (key, entry) in sortedEntries {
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
        // Check unicodeScalars so CRLF ("\r\n") grapheme clustering never hides standalone \r or \n.
        var field = raw
        if let first = field.unicodeScalars.first, "=+-@\t\r\n".unicodeScalars.contains(first) {
            field = "'" + field
        }
        guard field.contains(",") || field.contains("\"") || field.contains("\r") || field.contains("\n") else {
            return field
        }
        return "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}
