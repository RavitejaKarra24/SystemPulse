import Foundation
import Observation

/// Owns the long-term CPU usage log and its on-disk copy: one small JSON file per
/// UTC day under ~/Library/Application Support/SystemPulse/CPU Usage. Only days
/// that changed are rewritten, at most every few minutes and once more at quit.
@Observable
@MainActor
final class CPUUsageRecorder {
    private(set) var log: CPUUsageLog
    /// False until stored days are merged; saving waits so today's file is never
    /// replaced by the few minutes recorded since launch.
    private(set) var isLoaded: Bool
    /// Last persistence error if a save or clear failed; cleared on next success.
    private(set) var lastError: String?
    let directory: URL?

    @ObservationIgnored private let queue = DispatchQueue(label: "SystemPulse.CPUUsageLog", qos: .utility)
    @ObservationIgnored private var lastSave: Date?
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var hasLegacyFilesToSweep = false
    /// Generation bumped on `clear()` so in-flight saves from before Clear cannot re-create deleted files.
    @ObservationIgnored private var clearGeneration: UInt64 = 0

    static let saveInterval: TimeInterval = 300

    /// `directory == nil` keeps the log in memory only (tests and previews).
    init(directory: URL?, calendar: Calendar = .autoupdatingCurrent, loadImmediately: Bool = false) {
        self.directory = directory
        log = CPUUsageLog(calendar: calendar)
        isLoaded = directory == nil
        guard let directory else { return }
        if loadImmediately {
            completeLoad(Self.readAllWithMetadata(in: directory))
        } else {
            loadTask = Task.detached(priority: .utility) { [weak self] in
                let result = Self.readAllWithMetadata(in: directory)
                await self?.completeLoad(result)
            }
        }
    }

    static func live() -> CPUUsageRecorder {
        let base =
            FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return CPUUsageRecorder(
            directory: base.appendingPathComponent("SystemPulse", isDirectory: true)
                .appendingPathComponent("CPU Usage", isDirectory: true))
    }

    func record(
        _ groups: [ProcessGroup], interval: TimeInterval, at timestamp: Date,
        isWarm: Bool, thermalKnown: Bool = true
    ) {
        log.record(groups, interval: interval, at: timestamp, isWarm: isWarm, thermalKnown: thermalKnown)
        saveIfDue(now: timestamp)
    }

    func saveIfDue(now: Date = .now) {
        guard isLoaded, directory != nil else { return }
        if let lastSave, now.timeIntervalSince(lastSave) < Self.saveInterval, now >= lastSave { return }
        save(now: now, synchronously: false)
    }

    /// Writes pending changes in the background now (for example before sleep).
    func saveNow(now: Date = .now) {
        guard isLoaded, directory != nil else { return }
        save(now: now, synchronously: false)
    }

    /// Writes pending changes before the app exits.
    func flush(now: Date = .now) {
        guard let directory else { return }
        if !isLoaded { completeLoad(Self.readAllWithMetadata(in: directory)) }
        save(now: now, synchronously: true)
        // Also wait for an earlier background save that already took the changes.
        waitForPendingWrites()
    }

    /// Deletes all recorded history, in memory and on disk, enumerating every
    /// recognized history file so timezone changes can never leave zombie files behind.
    func clear(now: Date = .now, onComplete: (@MainActor @Sendable (Bool, String?) -> Void)? = nil) {
        guard isLoaded else {
            onComplete?(false, "History is still loading.")
            return
        }
        clearGeneration &+= 1
        log.removeAll()
        log.acknowledgeSavedDays(log.dirtyDaysSnapshot().revisions)
        hasLegacyFilesToSweep = false
        guard let directory else {
            lastError = nil
            onComplete?(true, nil)
            return
        }
        let targetDir = directory
        queue.async { [weak self] in
            let failure = Self.removeAllHistoryFiles(in: targetDir)
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.lastError = failure
                if let failure {
                    onComplete?(false, failure)
                } else {
                    onComplete?(true, nil)
                }
            }
        }
    }

    func waitForLoad() async { await loadTask?.value }

    func waitForPendingWrites() { queue.sync {} }

    private func completeLoad(_ loaded: LoadResult) {
        guard !isLoaded else { return }
        log.merge(loaded.buckets)
        if loaded.needsMigration {
            hasLegacyFilesToSweep = true
            let allDays = Set(log.buckets.keys.map { log.dayStart(for: $0) })
            log.markDaysDirty(allDays)
        }
        isLoaded = true
        loadTask = nil
    }

    private func save(now: Date, synchronously: Bool) {
        guard let directory else { return }
        lastSave = now
        let expired = log.prune(now: now)
        let snapshot = log.dirtyDaysSnapshot()
        var changes = snapshot.changes
        var revisions = snapshot.revisions
        for day in expired where changes[day] == nil {
            changes[day] = []
            revisions[day] = log.dayRevisions[day] ?? 0
        }
        let activeFileNames = Set(log.buckets.keys.map { Self.fileName(for: log.dayStart(for: $0)) })
        let shouldSweep = hasLegacyFilesToSweep || !expired.isEmpty
        guard !changes.isEmpty || shouldSweep else { return }

        let names = Dictionary(uniqueKeysWithValues: changes.keys.map { ($0, Self.fileName(for: $0)) })
        let pending = changes
        let capturedRevisions = revisions
        let generation = clearGeneration
        let cutoffName = Self.cutoffFileName(now: now)

        if synchronously {
            let outcome = queue.sync {
                Self.write(
                    pending, names: names, in: directory,
                    sweepOrphans: shouldSweep, activeFileNames: activeFileNames, cutoffName: cutoffName)
            }
            applyWriteOutcome(outcome, revisions: capturedRevisions, generation: generation, swept: shouldSweep)
        } else {
            queue.async { [weak self] in
                let outcome = Self.write(
                    pending, names: names, in: directory,
                    sweepOrphans: shouldSweep, activeFileNames: activeFileNames, cutoffName: cutoffName)
                Task { @MainActor [weak self] in
                    self?.applyWriteOutcome(
                        outcome, revisions: capturedRevisions, generation: generation, swept: shouldSweep)
                }
            }
        }
    }

    private func applyWriteOutcome(
        _ outcome: WriteOutcome, revisions: [Date: UInt64], generation: UInt64, swept: Bool
    ) {
        guard clearGeneration == generation else { return }
        let ack = revisions.filter { outcome.succeededDays.contains($0.key) }
        log.acknowledgeSavedDays(ack)
        if outcome.error == nil {
            lastError = nil
            if swept { hasLegacyFilesToSweep = false }
        } else {
            lastError = outcome.error
        }
    }

    // MARK: Files

    private struct WriteOutcome: Sendable {
        let succeededDays: Set<Date>
        let error: String?
    }

    private struct LoadResult: Sendable {
        let buckets: [CPUUsageBucket]
        let needsMigration: Bool
    }

    private nonisolated static func utcDayFormatter() -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = CPUUsageLog.utcCalendar
        formatter.timeZone = TimeZone(secondsFromGMT: 0)!
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }

    nonisolated static func fileName(for day: Date) -> String {
        "cpu-usage-\(utcDayFormatter().string(from: day)).json"
    }

    private nonisolated static func cutoffFileName(now: Date) -> String? {
        guard
            let cutoff = CPUUsageLog.utcCalendar.date(
                byAdding: .day, value: -CPUUsageLog.retentionDays,
                to: CPUUsageLog.utcCalendar.startOfDay(for: now))
        else { return nil }
        return fileName(for: cutoff)
    }

    private nonisolated static func isHistoryFile(_ url: URL) -> Bool {
        url.lastPathComponent.hasPrefix("cpu-usage-") && url.pathExtension == "json"
    }

    private nonisolated static func removeAllHistoryFiles(in directory: URL) -> String? {
        let manager = FileManager.default
        guard manager.fileExists(atPath: directory.path) else { return nil }
        do {
            let urls = try manager.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
            var failures = 0
            for url in urls where isHistoryFile(url) {
                do {
                    try manager.removeItem(at: url)
                } catch {
                    failures += 1
                }
            }
            if failures > 0 {
                return "Could not remove \(failures) CPU history file\(failures == 1 ? "" : "s")."
            }
            return nil
        } catch {
            return "Could not access CPU history folder."
        }
    }

    private nonisolated static func write(
        _ changes: [Date: [CPUUsageBucket]],
        names: [Date: String],
        in directory: URL,
        sweepOrphans: Bool,
        activeFileNames: Set<String>,
        cutoffName: String?
    ) -> WriteOutcome {
        let manager = FileManager.default
        let needsCreate = changes.values.contains { !$0.isEmpty }
        if needsCreate {
            do {
                try manager.createDirectory(at: directory, withIntermediateDirectories: true)
            } catch {
                return WriteOutcome(succeededDays: [], error: "Could not create CPU history folder.")
            }
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        encoder.outputFormatting = [.sortedKeys]
        var succeeded: Set<Date> = []
        var firstError: String?

        for (day, buckets) in changes {
            guard let name = names[day] else { continue }
            let url = directory.appendingPathComponent(name)
            if buckets.isEmpty {
                if !manager.fileExists(atPath: url.path) {
                    succeeded.insert(day)
                } else {
                    do {
                        try manager.removeItem(at: url)
                        succeeded.insert(day)
                    } catch {
                        firstError = firstError ?? "Could not delete expired CPU history file."
                    }
                }
            } else {
                do {
                    let data = try encoder.encode(StoredDay(version: StoredDay.currentVersion, buckets: buckets))
                    try data.write(to: url, options: .atomic)
                    succeeded.insert(day)
                } catch {
                    firstError = firstError ?? "Could not save CPU history to disk."
                }
            }
        }

        if sweepOrphans, firstError == nil, manager.fileExists(atPath: directory.path),
            let urls = try? manager.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
        {
            for url in urls where isHistoryFile(url) {
                let name = url.lastPathComponent
                let expiredByName = cutoffName.map { name < $0 } ?? false
                if expiredByName || !activeFileNames.contains(name) {
                    do {
                        try manager.removeItem(at: url)
                    } catch {
                        firstError = firstError ?? "Could not clean up outdated CPU history file."
                    }
                }
            }
        }

        return WriteOutcome(succeededDays: succeeded, error: firstError)
    }

    nonisolated static func readAll(in directory: URL) -> [CPUUsageBucket] {
        readAllWithMetadata(in: directory).buckets
    }

    /// Loads all recognized history files and deduplicates duplicate `bucket.start`
    /// snapshots across files (e.g., overlapping legacy local-timezone partitions)
    /// by keeping the most complete snapshot rather than summing duplicates.
    private nonisolated static func readAllWithMetadata(in directory: URL) -> LoadResult {
        let manager = FileManager.default
        guard
            let urls = try? manager.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
        else { return LoadResult(buckets: [], needsMigration: false) }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        var byStart: [Date: CPUUsageBucket] = [:]
        var needsMigration = false

        for url in urls.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) where isHistoryFile(url) {
            guard let data = try? Data(contentsOf: url),
                let day = try? decoder.decode(StoredDay.self, from: data),
                day.version >= 1, day.version <= StoredDay.currentVersion
            else { continue }
            if day.version < StoredDay.currentVersion { needsMigration = true }
            for raw in day.buckets {
                guard let valid = sanitized(raw) else { continue }
                let expectedFile = fileName(for: CPUUsageLog.utcCalendar.startOfDay(for: valid.start))
                if url.lastPathComponent != expectedFile { needsMigration = true }
                if let existing = byStart[valid.start] {
                    // Never sum overlapping disk files; keep the richer snapshot.
                    if valid.loggedSeconds > existing.loggedSeconds {
                        byStart[valid.start] = valid
                    }
                    needsMigration = true
                } else {
                    byStart[valid.start] = valid
                }
            }
        }
        return LoadResult(
            buckets: byStart.values.sorted { $0.start < $1.start },
            needsMigration: needsMigration)
    }

    private nonisolated static func sanitized(_ bucket: CPUUsageBucket) -> CPUUsageBucket? {
        guard bucket.start.timeIntervalSinceReferenceDate.isFinite,
            bucket.loggedSeconds.isFinite, bucket.loggedSeconds >= 0
        else { return nil }
        let warm =
            bucket.warmSeconds.isFinite && bucket.warmSeconds >= 0
            ? min(bucket.warmSeconds, bucket.loggedSeconds) : 0
        let known =
            bucket.thermalKnownSeconds.isFinite && bucket.thermalKnownSeconds >= 0
            ? min(max(bucket.thermalKnownSeconds, warm), bucket.loggedSeconds) : warm
        let validApps = bucket.apps.filter { $0.value.isValid }
        let validProcs = bucket.processes.filter { $0.value.isValid }
        return CPUUsageBucket(
            start: bucket.start,
            loggedSeconds: bucket.loggedSeconds,
            warmSeconds: warm,
            thermalKnownSeconds: known,
            apps: validApps,
            processes: validProcs
        )
    }

    private struct StoredDay: Codable {
        static let currentVersion = 2
        let version: Int
        let buckets: [CPUUsageBucket]
    }
}
