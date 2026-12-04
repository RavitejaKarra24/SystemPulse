import Foundation
import IOKit

/// Cumulative block-device byte counters, keyed per storage driver so mounting
/// or ejecting a drive never invents spikes or erases other drives' deltas.
struct DiskIOSnapshot: Sendable {
    var bytesRead: UInt64 = 0
    var bytesWritten: UInt64 = 0
    var timestamp: Date = .now
    /// Per-driver counters keyed by IORegistry entry ID. `nil` preserves
    /// compatibility with callers/tests providing only aggregate counters.
    var driverCounters: [String: ByteCounters]? = nil
    /// False when the IOKit query failed; unavailable reads must not reset baselines to zero.
    var isAvailable: Bool = true
}

/// Reads disk throughput counters from the `IOBlockStorageDriver` registry
/// entries. These are cumulative since boot, so callers difference two
/// snapshots per driver to get a rate.
enum DiskIOSampler {

    // Keys from IOKit/storage/IOBlockStorageDriver.h, which isn't surfaced to Swift.
    private static let statisticsKey = "Statistics"
    private static let bytesReadKey = "Bytes (Read)"
    private static let bytesWrittenKey = "Bytes (Write)"

    static func snapshot() -> DiskIOSnapshot {
        var snapshot = DiskIOSnapshot()

        var iterator: io_iterator_t = 0
        guard
            IOServiceGetMatchingServices(
                kIOMainPortDefault,
                IOServiceMatching("IOBlockStorageDriver"),
                &iterator
            ) == KERN_SUCCESS
        else {
            snapshot.isAvailable = false
            return snapshot
        }
        defer { IOObjectRelease(iterator) }

        var counters: [String: ByteCounters] = [:]
        var index = 0
        while true {
            let drive = IOIteratorNext(iterator)
            guard drive != 0 else { break }
            defer { IOObjectRelease(drive) }

            var propsRef: Unmanaged<CFMutableDictionary>?
            guard IORegistryEntryCreateCFProperties(drive, &propsRef, kCFAllocatorDefault, 0) == KERN_SUCCESS,
                let props = propsRef?.takeRetainedValue() as? [String: Any],
                let stats = props[statisticsKey] as? [String: Any]
            else { continue }

            let readBytes = (stats[bytesReadKey] as? NSNumber)?.uint64Value ?? 0
            let writeBytes = (stats[bytesWrittenKey] as? NSNumber)?.uint64Value ?? 0

            var entryID: UInt64 = 0
            let key: String
            if IORegistryEntryGetRegistryEntryID(drive, &entryID) == KERN_SUCCESS, entryID != 0 {
                key = "ioreg:\(entryID)"
            } else {
                key = "driver:\(index)"
                index += 1
            }
            counters[key] = ByteCounters(first: readBytes, second: writeBytes)
            snapshot.bytesRead = saturatingAdd(snapshot.bytesRead, readBytes)
            snapshot.bytesWritten = saturatingAdd(snapshot.bytesWritten, writeBytes)
        }

        snapshot.driverCounters = counters
        return snapshot
    }

    private static func saturatingAdd(_ lhs: UInt64, _ rhs: UInt64) -> UInt64 {
        let sum = lhs.addingReportingOverflow(rhs)
        return sum.overflow ? .max : sum.partialValue
    }
}
