import Foundation

/// Two cumulative byte channels (receive/send or read/write).
struct ByteCounters: Sendable {
    var first: UInt64
    var second: UInt64
}

/// Differences only counters present in both samples. A new device/interface
/// establishes a baseline; removing one cannot erase another one's traffic.
struct CounterRateTracker {
    private var previous: (counters: [String: ByteCounters], timestamp: Date)?
    private(set) var firstRate: Double = 0
    private(set) var secondRate: Double = 0
    private(set) var firstTotal: UInt64 = 0
    private(set) var secondTotal: UInt64 = 0
    /// True only when the most recent `apply` measured a valid positive interval
    /// against an existing baseline (not a first/reset baseline or invalid timestamp).
    private(set) var hasMeasuredInterval = false

    /// Forget the rate interval, not the observed session totals. Bytes during
    /// suspension are deliberately unobserved, rather than smeared over wake.
    mutating func resetBaseline() {
        previous = nil
        firstRate = 0
        secondRate = 0
        hasMeasuredInterval = false
    }

    @discardableResult
    mutating func apply(_ counters: [String: ByteCounters], at timestamp: Date) -> Bool {
        firstRate = 0
        secondRate = 0
        hasMeasuredInterval = false
        guard timestamp.timeIntervalSince1970.isFinite else { return false }
        if let previous {
            let elapsed = timestamp.timeIntervalSince(previous.timestamp)
            // Do not consume an out-of-order reading or count the same bytes twice.
            guard elapsed.isFinite, elapsed > 0 else { return false }
            var firstDelta: UInt64 = 0
            var secondDelta: UInt64 = 0
            var matched = false
            for (key, current) in counters {
                guard let prior = previous.counters[key] else { continue }
                matched = true
                firstDelta = Self.add(firstDelta, current.first >= prior.first ? current.first - prior.first : 0)
                secondDelta = Self.add(secondDelta, current.second >= prior.second ? current.second - prior.second : 0)
            }
            firstRate = Double(firstDelta) / elapsed
            secondRate = Double(secondDelta) / elapsed
            firstTotal = Self.add(firstTotal, firstDelta)
            secondTotal = Self.add(secondTotal, secondDelta)
            hasMeasuredInterval = matched
        }
        previous = (counters, timestamp)
        return hasMeasuredInterval
    }

    private static func add(_ lhs: UInt64, _ rhs: UInt64) -> UInt64 {
        let sum = lhs.addingReportingOverflow(rhs)
        return sum.overflow ? .max : sum.partialValue
    }
}
