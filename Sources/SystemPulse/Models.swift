import AppKit
import Foundation

// MARK: - Process

/// Stable process incarnation: PID plus kernel start timestamp, preventing PID reuse collisions.
struct ProcessIdentity: Equatable, Hashable, Sendable {
    let pid: pid_t
    let startTime: TimeInterval?

    /// Two timestamps represent the same incarnation when both match within 1 ms.
    func matches(_ other: ProcessIdentity) -> Bool {
        guard pid == other.pid else { return false }
        switch (startTime, other.startTime) {
        case (let lhs?, let rhs?): return abs(lhs - rhs) < 0.001
        case (nil, nil): return true
        default: return false
        }
    }
}

struct ProcessStat: Identifiable, Sendable, Hashable {
    let id: pid_t
    let name: String
    let executablePath: String
    let bundlePath: String?
    let bundleIdentifier: String?
    let cpu: Double  // real-time share of total CPU capacity (0-100, all cores = 100)
    let memory: UInt64  // resident bytes
    let threadCount: Int
    let iconKey: String  // cache key for icon lookup
    let startTime: TimeInterval?

    init(
        id: pid_t,
        name: String,
        executablePath: String,
        bundlePath: String?,
        bundleIdentifier: String?,
        cpu: Double,
        memory: UInt64,
        threadCount: Int,
        iconKey: String,
        startTime: TimeInterval? = nil
    ) {
        self.id = id
        self.name = name
        self.executablePath = executablePath
        self.bundlePath = bundlePath
        self.bundleIdentifier = bundleIdentifier
        self.cpu = cpu
        self.memory = memory
        self.threadCount = threadCount
        self.iconKey = iconKey
        self.startTime = startTime
    }

    var identity: ProcessIdentity { ProcessIdentity(pid: id, startTime: startTime) }
    var startDate: Date? { startTime.map { Date(timeIntervalSince1970: $0) } }
    var memoryMB: Double { Double(memory) / 1_048_576 }
    var memoryFormatted: String { ByteFormatter.format(memory) }
    var cpuFormatted: String { String(format: "%.2f%%", cpu) }
}

/// A group of processes rolled up under one app (or the synthetic "System" group).
struct ProcessGroup: Identifiable, Sendable, Equatable {
    let id: String
    let name: String
    let iconKey: String?
    let isSystemGroup: Bool
    let processes: [ProcessStat]  // sorted desc by relevance; processes[0] is the current CPU leader

    var totalCPU: Double { processes.reduce(0) { $0 + $1.cpu } }
    var totalMemory: UInt64 {
        processes.reduce(0) { total, proc in
            let sum = total.addingReportingOverflow(proc.memory)
            return sum.overflow ? .max : sum.partialValue
        }
    }
    var totalThreads: Int { processes.reduce(0) { $0 + $1.threadCount } }
    var extraCount: Int { max(0, processes.count - 1) }
    var main: ProcessStat? { processes.first }

    /// Prefers the earliest-started process (typically the main app process) over a transient helper.
    var representativeProcess: ProcessStat? {
        processes.min { lhs, rhs in
            switch (lhs.startTime, rhs.startTime) {
            case (let l?, let r?) where l != r: return l < r
            default: return lhs.id < rhs.id
            }
        } ?? processes.first
    }
}

// MARK: - Disk

/// Filesystem object identity (`st_dev`, `st_ino`) captured during scan and revalidated before Trash.
struct FileIdentity: Equatable, Hashable, Sendable {
    let device: UInt64
    let inode: UInt64
}

struct DiskCategory: Identifiable, Sendable, Equatable {
    let id: String
    let name: String
    let icon: String
    var bytes: UInt64
    var items: [DiskItem]

    var sizeFormatted: String { ByteFormatter.formatStorage(bytes) }
}

struct DiskItem: Identifiable, Equatable, Sendable {
    let id: String  // full path, unique
    let name: String
    let path: String
    let bytes: UInt64
    let fileCount: Int
    let isDirectory: Bool
    let categoryName: String
    let safeToDelete: Bool
    let safetyNote: String
    let fileIdentity: FileIdentity?
    let isIncomplete: Bool

    init(
        id: String,
        name: String,
        path: String,
        bytes: UInt64,
        fileCount: Int,
        isDirectory: Bool,
        categoryName: String,
        safeToDelete: Bool,
        safetyNote: String,
        fileIdentity: FileIdentity? = nil,
        isIncomplete: Bool = false
    ) {
        self.id = id
        self.name = name
        self.path = path
        self.bytes = bytes
        self.fileCount = fileCount
        self.isDirectory = isDirectory
        self.categoryName = categoryName
        self.safeToDelete = safeToDelete
        self.safetyNote = safetyNote
        self.fileIdentity = fileIdentity
        self.isIncomplete = isIncomplete
    }

    var sizeFormatted: String { ByteFormatter.formatStorage(bytes) }
}

// MARK: - Network

struct NetworkSnapshot: Sendable {
    var bytesIn: UInt64 = 0
    var bytesOut: UInt64 = 0
    var timestamp: Date = .now
    /// Per-interface counters avoid spikes when links appear/disappear. `nil`
    /// preserves compatibility with callers providing only aggregate counters.
    var interfaceCounters: [String: ByteCounters]? = nil
    /// The same interface reading used by aggregate counters, avoiding a second OS query.
    var interfaces: [NetworkInterfaceSnapshot]? = nil
}

// MARK: - Memory Breakdown

struct MemoryBreakdown: Sendable {
    let app: UInt64
    let wired: UInt64
    let compressed: UInt64
    let cached: UInt64
    let free: UInt64
    let total: UInt64
    /// Bytes currently used by swap, not cumulative page-outs or compressed RAM.
    let swapUsed: UInt64?

    init(
        app: UInt64, wired: UInt64, compressed: UInt64, cached: UInt64,
        free: UInt64, total: UInt64, swapUsed: UInt64? = nil
    ) {
        self.app = app
        self.wired = wired
        self.compressed = compressed
        self.cached = cached
        self.free = free
        self.total = total
        self.swapUsed = swapUsed
    }

    var hasReading: Bool { total > 0 }

    var used: UInt64 {
        let first = app.addingReportingOverflow(wired)
        let partial = first.overflow ? .max : first.partialValue
        let second = partial.addingReportingOverflow(compressed)
        return second.overflow ? .max : second.partialValue
    }

    var usedPercent: Double {
        total > 0 ? min(100, Double(used) / Double(total) * 100) : 0
    }

    /// Rough memory pressure signal derived from free+cached headroom.
    /// Returns `.normal` when `total == 0` (no reading yet) so startup never flashes Critical.
    var pressure: MemoryPressure {
        guard total > 0 else { return .normal }
        let reclaimable = Double(free) + Double(cached)
        let headroom = reclaimable / Double(total)
        if headroom < 0.08 { return .critical }
        if headroom < 0.18 { return .warning }
        return .normal
    }
}

enum MemoryPressure: String, Sendable {
    case normal = "Normal"
    case warning = "Elevated"
    case critical = "Critical"
}

// MARK: - Power

struct PowerInfo: Sendable {
    var hasBattery = false
    var chargePercent: Double = 0
    var hasChargeReading = false
    var lowPowerModeEnabled: Bool?
    var isCharging = false
    var isFullyCharged = false
    var isPluggedIn = false
    /// Seconds until empty (or until full while charging). `nil` while macOS calibrates.
    var timeRemaining: TimeInterval?
    var cycleCount: Int = 0
    var hasCycleCountReading = false
    var designCycleCount: Int = 0
    /// Full-charge capacity as a share of design capacity.
    var healthPercent: Double = 0
    var fullChargeCapacity: Int = 0
    var designCapacity: Int = 0
    var temperatureC: Double?
    var adapterName: String?
    var adapterWatts: Int?
    /// Hardware-reported system input; not a calibrated wall-power measurement.
    var systemPowerWatts: Double?
    /// Battery flow: positive while charging, negative while discharging.
    var batteryPowerWatts: Double?
    var condition: String = "Normal"

    var stateLabel: String {
        guard hasBattery else { return isPluggedIn ? "AC Power" : "—" }
        if isCharging { return "Charging" }
        if isFullyCharged { return "Fully Charged" }
        if isPluggedIn { return "Plugged In" }
        return hasChargeReading ? "On Battery" : "Battery state unavailable"
    }

    /// Describes observed state, never claims to know an optimized-charging limit.
    var chargingExplanation: String {
        guard hasBattery else { return "No internal battery readings are available." }
        if isCharging { return "macOS is charging the battery. The time estimate may change with workload." }
        if isFullyCharged { return "The battery is fully charged; no time-to-full estimate is needed." }
        if isPluggedIn {
            return
                "Connected, not charging. macOS may pause charging for optimization or temperature; the exact reason and charge limit are not exposed here."
        }
        guard hasChargeReading else { return "Battery charging state is unavailable from macOS." }
        return "Running on battery. Time remaining is a macOS estimate, not a guaranteed runtime."
    }

    /// Apple treats a battery below 80% of design capacity as needing service.
    var isHealthy: Bool { healthPercent == 0 || healthPercent >= 80 }

    var timeRemainingFormatted: String {
        guard let timeRemaining, timeRemaining.isFinite, timeRemaining > 0,
            timeRemaining < Double(Int.max)
        else {
            if isFullyCharged { return "Fully charged" }
            // On AC but not charging is the steady state under optimized
            // charging — macOS publishes no estimate, and none is being made.
            if isPluggedIn && !isCharging { return "Not charging" }
            return "Estimating…"
        }
        let total = Int(timeRemaining)
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let span = hours > 0 ? "\(hours)h \(minutes)m" : "\(minutes)m"
        return isCharging ? "\(span) to full" : "\(span) left"
    }
}

// MARK: - System Info

struct SystemInfo: Sendable {
    var loadAverage1: Double = 0
    var loadAverage5: Double = 0
    var loadAverage15: Double = 0
    var processCount: Int = 0
    var uptime: TimeInterval = 0
    var thermalState: ProcessInfo.ThermalState = .nominal
    var coreCount: Int = ProcessInfo.processInfo.activeProcessorCount
}

// MARK: - Toast

struct ToastMessage: Identifiable, Equatable {
    let id = UUID()
    let text: String
    let isError: Bool

    static func == (lhs: ToastMessage, rhs: ToastMessage) -> Bool { lhs.id == rhs.id }
}

// MARK: - Byte Formatter

enum ByteFormatter {
    /// Binary (base-1024) formatting for RAM and network/disk byte totals.
    static func format(_ bytes: UInt64) -> String {
        formatBinary(bytes, units: ["B", "KiB", "MiB", "GiB", "TiB", "PiB", "EiB"])
    }

    /// Decimal (base-1000) formatting for storage capacity and file sizes, matching macOS Finder & Settings.
    static func formatStorage(_ bytes: UInt64) -> String {
        formatDecimal(bytes, units: ["B", "KB", "MB", "GB", "TB", "PB", "EB"])
    }

    /// Safe Double-to-byte formatting for chart formatters; never traps on NaN, infinity, or overflow.
    static func formatBytes(_ value: Double) -> String {
        guard value.isFinite, value >= 0 else { return "—" }
        if value >= Double(UInt64.max) { return format(.max) }
        return format(UInt64(value))
    }

    private static func formatBinary(_ bytes: UInt64, units: [String]) -> String {
        if bytes < 1024 { return "\(bytes) \(units[0])" }
        var scaled = Double(bytes)
        var unit = 0
        while scaled >= 1024, unit < units.count - 1 {
            scaled /= 1024
            unit += 1
        }
        return formatScaled(scaled, unit: units[unit], integerThreshold: 100)
    }

    private static func formatDecimal(_ bytes: UInt64, units: [String]) -> String {
        if bytes < 1000 { return "\(bytes) \(units[0])" }
        var scaled = Double(bytes)
        var unit = 0
        while scaled >= 1000, unit < units.count - 1 {
            scaled /= 1000
            unit += 1
        }
        return formatScaled(scaled, unit: units[unit], integerThreshold: 100)
    }

    private static func formatScaled(_ value: Double, unit: String, integerThreshold: Double) -> String {
        if value >= integerThreshold { return String(format: "%.0f %@", value, unit) }
        if value >= 10 { return String(format: "%.1f %@", value, unit) }
        return String(format: "%.2f %@", value, unit)
    }

    static func formatRate(_ bytesPerSec: Double) -> String {
        guard bytesPerSec.isFinite, bytesPerSec >= 0 else { return "0 B/s" }
        if bytesPerSec >= 1_073_741_824 {
            return String(format: "%.1f GiB/s", bytesPerSec / 1_073_741_824)
        } else if bytesPerSec >= 1_048_576 {
            return String(format: "%.1f MiB/s", bytesPerSec / 1_048_576)
        } else if bytesPerSec >= 1024 {
            return String(format: "%.1f KiB/s", bytesPerSec / 1024)
        } else {
            return String(format: "%.0f B/s", bytesPerSec)
        }
    }

    static func formatUptime(_ interval: TimeInterval) -> String {
        guard interval.isFinite, interval > 0, interval < Double(Int.max) else { return "0m" }
        let total = Int(interval)
        let days = total / 86_400
        let hours = (total % 86_400) / 3_600
        let minutes = (total % 3_600) / 60
        if days > 0 {
            return "\(days)d \(hours)h \(minutes)m"
        }
        if hours > 0 {
            return "\(hours)h \(minutes)m"
        }
        return "\(minutes)m"
    }
}

// MARK: - Load coloring

enum LoadColor {
    static func forPercent(_ value: Double) -> ColorToken {
        if value >= 85 { return .critical }
        if value >= 65 { return .warning }
        return .normal
    }

    enum ColorToken {
        case normal, warning, critical
    }
}
