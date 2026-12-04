import Foundation

extension MonitorStore {
    /// Capture latest-known readings once, only on user request. Device identity,
    /// process lists, IP addresses, paths and volume names never cross this boundary.
    func diagnosticSnapshot(capturedAt: Date = .now) -> DiagnosticSnapshot {
        // After sleep or terminal shutdown, invalidated live readings must not be exported as current.
        let readingsValid = pollingState != .suspended && pollingState != .stopped
        let memoryAvailable = readingsValid && memoryTotal > 0
        let networkAvailable =
            readingsValid && hasMeasuredNetworkInterval && networkInterfaces.contains(where: \.isPresent)
        let capacityTotal =
            readingsValid ? (selectedVolume.map(\.totalBytes) ?? (diskTotal > 0 ? diskTotal : nil)) : nil
        // A selected volume with unavailable metadata must not silently export home-volume values.
        let capacityAvailable =
            readingsValid ? (selectedVolume.map(\.availableBytes) ?? (diskTotal > 0 ? diskFree : nil)) : nil
        let pressure: DiagnosticMemoryPressure?
        if memoryAvailable {
            switch memoryBreakdown.pressure {
            case .normal: pressure = .normal
            case .warning: pressure = .warning
            case .critical: pressure = .critical
            }
        } else {
            pressure = nil
        }
        return DiagnosticSnapshot(
            capturedAt: capturedAt,
            appVersion: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "development",
            cpuPercent: readingsValid && hasCPUReading ? Self.nonnegativeFinite(cpuUsage) : nil,
            memoryUsedBytes: memoryAvailable ? memoryUsed : nil,
            memoryTotalBytes: memoryAvailable ? memoryTotal : nil,
            swapUsedBytes: memoryAvailable ? memoryBreakdown.swapUsed : nil,
            memoryPressureEstimate: pressure,
            networkDownloadBytesPerSecond: networkAvailable ? Self.nonnegativeFinite(netInRate) : nil,
            networkUploadBytesPerSecond: networkAvailable ? Self.nonnegativeFinite(netOutRate) : nil,
            networkSessionBytesIn: networkAvailable ? sessionBytesIn : nil,
            networkSessionBytesOut: networkAvailable ? sessionBytesOut : nil,
            volumeTotalBytes: capacityTotal,
            volumeAvailableBytes: capacityAvailable,
            batteryChargePercent: readingsValid && power.hasBattery && power.hasChargeReading
                ? Self.nonnegativeFinite(power.chargePercent) : nil,
            batteryHealthPercent: readingsValid && power.healthPercent > 0
                ? Self.nonnegativeFinite(power.healthPercent) : nil,
            isCharging: readingsValid && power.hasChargeReading ? power.isCharging : nil,
            isPluggedIn: readingsValid ? (power.isPluggedIn ? true : (power.hasChargeReading ? false : nil)) : nil,
            lowPowerModeEnabled: readingsValid ? power.lowPowerModeEnabled : nil,
            systemPowerWatts: readingsValid ? power.systemPowerWatts.flatMap(Self.nonnegativeFinite) : nil,
            batteryPowerWatts: readingsValid ? power.batteryPowerWatts.flatMap { $0.isFinite ? $0 : nil } : nil,
            history: diagnosticHistory(endingAt: capturedAt)
        )
    }

    private func diagnosticHistory(endingAt timestamp: Date) -> [DiagnosticHistoryRow]? {
        // Export a fixed, disclosed window, independent of any frozen/selected chart.
        let series: [(DiagnosticMetric, MetricHistory)] = [
            (.cpuPercent, cpuTimeline), (.memoryUsedBytes, memoryTimeline),
            (.networkDownloadBytesPerSecond, downloadTimeline),
            (.networkUploadBytesPerSecond, uploadTimeline), (.systemPowerWatts, powerDrawTimeline),
        ]
        var rows: [DiagnosticHistoryRow] = []
        for (metric, history) in series {
            for point in history.points(in: .fiveMinutes, endingAt: timestamp) {
                rows.append(DiagnosticHistoryRow(timestamp: point.timestamp, metric: metric, value: point.value))
            }
        }
        rows.sort {
            if $0.timestamp == $1.timestamp { return $0.metric.rawValue < $1.metric.rawValue }
            return $0.timestamp < $1.timestamp
        }
        return rows.isEmpty ? nil : rows
    }

    private static func nonnegativeFinite(_ value: Double) -> Double? {
        value.isFinite && value >= 0 ? value : nil
    }
}
