import Foundation
import Observation

/// Owns the long-term CPU usage log and its on-disk copy: one small JSON file per
/// local day under ~/Library/Application Support/SystemPulse/CPU Usage. Only days
/// that changed are rewritten, at most every few minutes and once more at quit.
@Observable
@MainActor
final class CPUUsageRecorder {
    private(set) var log: CPUUsageLog
    /// False until stored days are merged; saving waits so today's file is never
    /// replaced by the few minutes recorded since launch.
    private(set) var isLoaded: Bool
    let directory: URL?

    @ObservationIgnored private let queue = DispatchQueue(label: "SystemPulse.CPUUsageLog", qos: .utility)
    @ObservationIgnored private var lastSave: Date?
    @ObservationIgnored private var loadTask: Task<Void, Never>?

    static let saveInterval: TimeInterval = 300

    /// `directory == nil` keeps the log in memory only (tests and previews).
    init(directory: URL?, calendar: Calendar = .current, loadImmediately: Bool = false) {
        self.directory = directory
        log = CPUUsageLog(calendar: calendar)
        isLoaded = directory == nil
        guard let directory else { return }
        if loadImmediately {
            completeLoad(Self.readAll(in: directory))
        } else {
            loadTask = Task.detached(priority: .utility) { [weak self] in
                let buckets = Self.readAll(in: directory)
                await self?.completeLoad(buckets)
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

    func record(_ groups: [ProcessGroup], interval: TimeInterval, at timestamp: Date, isWarm: Bool) {
        log.record(groups, interval: interval, at: timestamp, isWarm: isWarm)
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
        if !isLoaded { completeLoad(Self.readAll(in: directory)) }
        save(now: now, synchronously: true)
        // Also wait for an earlier background save that already took the changes.
        waitForPendingWrites()
    }

    /// Deletes all recorded history, in memory and on disk.
    func clear(now: Date = .now) {
        guard isLoaded else { return }
        log.removeAll()
        save(now: now, synchronously: false)
    }

    func waitForLoad() async { await loadTask?.value }

    func waitForPendingWrites() { queue.sync {} }

    private func completeLoad(_ buckets: [CPUUsageBucket]) {
        guard !isLoaded else { return }
        log.merge(buckets)
        isLoaded = true
        loadTask = nil
    }

    private func save(now: Date, synchronously: Bool) {
        guard let directory else { return }
        lastSave = now
        let expired = log.prune(now: now)
        var changes = log.takeDirtyDays()
        for day in expired where changes[day] == nil { changes[day] = [] }
        guard !changes.isEmpty else { return }
        let names = Dictionary(uniqueKeysWithValues: changes.keys.map { ($0, Self.fileName(for: $0, log.calendar)) })
        let pending = changes
        let work: @Sendable () -> Void = { Self.write(pending, names: names, in: directory) }
        if synchronously { queue.sync(execute: work) } else { queue.async(execute: work) }
    }

    // MARK: Files

    private nonisolated static func fileName(for day: Date, _ calendar: Calendar) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        return "cpu-usage-\(formatter.string(from: day)).json"
    }

    private nonisolated static func write(_ changes: [Date: [CPUUsageBucket]], names: [Date: String], in directory: URL)
    {
        let manager = FileManager.default
        try? manager.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        encoder.outputFormatting = [.sortedKeys]
        for (day, buckets) in changes {
            guard let name = names[day] else { continue }
            let url = directory.appendingPathComponent(name)
            if buckets.isEmpty {
                try? manager.removeItem(at: url)
            } else if let data = try? encoder.encode(StoredDay(version: StoredDay.currentVersion, buckets: buckets)) {
                try? data.write(to: url, options: .atomic)
            }
        }
    }

    nonisolated static func readAll(in directory: URL) -> [CPUUsageBucket] {
        let manager = FileManager.default
        guard
            let urls = try? manager.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
        else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        var buckets: [CPUUsageBucket] = []
        for url in urls where url.lastPathComponent.hasPrefix("cpu-usage-") && url.pathExtension == "json" {
            guard let data = try? Data(contentsOf: url),
                let day = try? decoder.decode(StoredDay.self, from: data),
                day.version <= StoredDay.currentVersion
            else { continue }
            buckets.append(
                contentsOf: day.buckets.filter {
                    $0.start.timeIntervalSinceReferenceDate.isFinite && $0.loggedSeconds.isFinite
                        && $0.loggedSeconds >= 0
                })
        }
        return buckets
    }

    private struct StoredDay: Codable {
        static let currentVersion = 1
        let version: Int
        let buckets: [CPUUsageBucket]
    }
}
