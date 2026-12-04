import SwiftUI

// MARK: - Overview strip (live headline stats)

struct OverviewStrip: View {
    let store: MonitorStore
    let tab: MetricTab

    var body: some View {
        GlassCard(padding: 12) {
            HStack(spacing: 0) {
                switch tab {
                case .overview, .disk:
                    EmptyView()
                case .cpu:
                    metricBlock(
                        title: "CPU",
                        value: store.hasCPUReading ? String(format: "%.0f%%", store.cpuUsage) : "—",
                        subtitle: store.hasCPUReading
                            ? "peak \(String(format: "%.0f%%", store.cpuPeak))" : "sampling…",
                        color: Theme.accentBlue
                    )
                    divider
                    metricBlock(
                        title: "Load",
                        value: store.systemInfo.uptime > 0
                            ? String(format: "%.2f", store.systemInfo.loadAverage1) : "—",
                        subtitle: store.systemInfo.uptime > 0
                            ? String(
                                format: "%.2f · %.2f", store.systemInfo.loadAverage5, store.systemInfo.loadAverage15)
                            : "load averages",
                        color: Theme.accentBlue
                    )
                    divider
                    metricBlock(
                        title: "Top",
                        value: truncated(store.topProcessName, 10),
                        subtitle: store.topProcessName == "—"
                            ? "sampling…" : String(format: "%.1f%%", store.topProcessCPU),
                        color: Theme.accent(for: .cpu)
                    )
                case .memory:
                    metricBlock(
                        title: "Used",
                        value: store.memoryBreakdown.hasReading ? String(format: "%.0f%%", store.memoryUsage) : "—",
                        subtitle: store.memoryBreakdown.hasReading
                            ? ByteFormatter.format(store.memoryUsed) : "sampling…",
                        color: Theme.accentViolet
                    )
                    divider
                    metricBlock(
                        title: "Headroom",
                        value: store.memoryBreakdown.hasReading ? store.memoryBreakdown.pressure.rawValue : "—",
                        subtitle: "estimated pressure",
                        color: store.memoryBreakdown.hasReading
                            ? Theme.pressureColor(store.memoryBreakdown.pressure) : Theme.textSecondary
                    )
                    divider
                    metricBlock(
                        title: "Wired",
                        value: store.memoryBreakdown.hasReading
                            ? ByteFormatter.format(store.memoryBreakdown.wired) : "—",
                        subtitle: store.memoryBreakdown.hasReading
                            ? "compressed \(ByteFormatter.format(store.memoryBreakdown.compressed))" : "sampling…",
                        color: Theme.accentViolet
                    )
                case .network:
                    metricBlock(
                        title: "Down",
                        value: store.hasMeasuredNetworkInterval
                            ? ByteFormatter.formatRate(store.networkPageInRate) : "—",
                        subtitle: "\(store.networkPeakLabel) \(ByteFormatter.formatRate(store.networkPageInPeak))",
                        color: Theme.accentTeal
                    )
                    divider
                    metricBlock(
                        title: "Up",
                        value: store.hasMeasuredNetworkInterval
                            ? ByteFormatter.formatRate(store.networkPageOutRate) : "—",
                        subtitle: "\(store.networkPeakLabel) \(ByteFormatter.formatRate(store.networkPageOutPeak))",
                        color: Theme.accentBlue
                    )
                    divider
                    metricBlock(
                        title: "Session",
                        value: ByteFormatter.format(store.networkPageTotalBytes),
                        subtitle: "total transferred",
                        color: Theme.accent(for: .network)
                    )
                case .power:
                    metricBlock(
                        title: store.power.hasBattery ? "Charge" : "Source",
                        value: store.power.hasBattery
                            ? (store.power.hasChargeReading ? String(format: "%.0f%%", store.power.chargePercent) : "—")
                            : (store.power.isPluggedIn ? "AC" : "—"),
                        subtitle: store.power.stateLabel,
                        color: Theme.accent(for: .power)
                    )
                    divider
                    metricBlock(
                        title: "Draw",
                        value: store.power.systemPowerWatts.map { String(format: "%.1f W", $0) } ?? "—",
                        subtitle: store.powerDrawPeak > 0
                            ? "peak \(String(format: "%.1f W", store.powerDrawPeak))" : "peak unavailable",
                        color: Theme.accentOrange
                    )
                    divider
                    metricBlock(
                        title: store.power.hasBattery ? "Health" : "Adapter",
                        value: store.power.hasBattery
                            ? (store.power.healthPercent > 0
                                ? String(format: "%.0f%%", min(100, store.power.healthPercent)) : "—")
                            : (store.power.adapterWatts.map { "\($0) W" } ?? "—"),
                        subtitle: store.power.hasBattery
                            ? (store.power.hasCycleCountReading
                                ? "\(store.power.cycleCount) cycles" : "cycles unavailable")
                            : "power adapter",
                        color: store.power.isHealthy ? Theme.accentGreen : Theme.accentOrange
                    )
                }
            }
        }
    }

    private var divider: some View {
        Rectangle()
            .fill(Theme.dividerColor)
            .frame(width: 1, height: 36)
            .padding(.horizontal, 8)
    }

    private func metricBlock(title: String, value: String, subtitle: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title.uppercased())
                .font(Theme.smallCaption)
                .tracking(0.5)
                .foregroundStyle(Theme.textTertiary)
            Text(value)
                .font(Theme.valueFont)
                .foregroundStyle(color)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            Text(subtitle)
                .font(Theme.smallCaption)
                .foregroundStyle(Theme.textTertiary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func truncated(_ s: String, _ n: Int) -> String {
        s.count <= n ? s : String(s.prefix(n - 1)) + "…"
    }
}

// MARK: - Per-core CPU

struct PerCoreCPUCard: View {
    let cores: [Double]

    var body: some View {
        GlassCard(padding: 12) {
            VStack(alignment: .leading, spacing: 10) {
                SectionLabel(
                    text: "Core activity",
                    trailing: cores.isEmpty ? "Sampling…" : "\(cores.count) cores · % used")

                if cores.isEmpty {
                    Text("Sampling…")
                        .font(Theme.captionFont)
                        .foregroundStyle(Theme.textTertiary)
                } else {
                    let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: min(cores.count, 8))
                    LazyVGrid(columns: columns, spacing: 6) {
                        ForEach(Array(cores.enumerated()), id: \.offset) { index, usage in
                            VStack(spacing: 5) {
                                Text("C\(index + 1)")
                                    .font(Theme.rounded(9, weight: .medium))
                                    .foregroundStyle(Theme.textSecondary)
                                Text(String(format: "%.0f", usage))
                                    .font(Theme.rounded(12, weight: .bold))
                                    .monospacedDigit()
                                    .foregroundStyle(usage > 80 ? Theme.accentOrange : Theme.accentBlue)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .background(
                                Theme.accentBlue.opacity(0.07 + min(100, max(0, usage)) / 100 * 0.3),
                                in: RoundedRectangle(cornerRadius: 9)
                            )
                            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Theme.accentBlue.opacity(0.18)))
                            .help(String(format: "Core %d: %.1f%% used", index + 1, usage))
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Memory breakdown

struct MemoryBreakdownCard: View {
    let breakdown: MemoryBreakdown

    private struct Segment: Identifiable {
        let id: String
        let label: String
        let bytes: UInt64
        let color: Color
    }

    private var segments: [Segment] {
        [
            .init(id: "app", label: "App", bytes: breakdown.app, color: Theme.accentBlue),
            .init(id: "wired", label: "Wired", bytes: breakdown.wired, color: Theme.accentViolet),
            .init(id: "compressed", label: "Compressed", bytes: breakdown.compressed, color: Theme.accentTeal),
            .init(id: "cached", label: "Cached", bytes: breakdown.cached, color: Theme.accentOrange),
            .init(id: "free", label: "Free", bytes: breakdown.free, color: Theme.accentGreen.opacity(0.7)),
        ]
    }

    private var total: Double {
        Double(max(breakdown.total, 1))
    }

    var body: some View {
        let currentSegments = segments
        let segmentSum = currentSegments.reduce(0.0) { $0 + Double($1.bytes) }
        let denominator = max(total, segmentSum)
        GlassCard(padding: 14) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    SectionLabel(text: "Breakdown")
                    if breakdown.hasReading {
                        HStack(spacing: 5) {
                            Circle()
                                .fill(Theme.pressureColor(breakdown.pressure))
                                .frame(width: 6, height: 6)
                            Text(breakdown.pressure.rawValue + " · estimate")
                                .font(Theme.smallCaption)
                                .foregroundStyle(Theme.pressureColor(breakdown.pressure))
                                .help("Estimated from free and cached memory, not macOS's exact memory-pressure signal")
                        }
                    } else {
                        Text("Sampling…")
                            .font(Theme.smallCaption)
                            .foregroundStyle(Theme.textSecondary)
                    }
                }

                // Stacked bar
                GeometryReader { geo in
                    HStack(spacing: 0) {
                        ForEach(currentSegments) { seg in
                            let w = geo.size.width * CGFloat(Double(seg.bytes) / denominator)
                            if seg.bytes > 0 {
                                RoundedRectangle(cornerRadius: 3, style: .continuous)
                                    .fill(
                                        LinearGradient(
                                            colors: [seg.color, seg.color.opacity(0.7)], startPoint: .top,
                                            endPoint: .bottom)
                                    )
                                    .frame(width: w)
                                    .help("\(seg.label): \(ByteFormatter.format(seg.bytes))")
                            }
                        }
                    }
                }
                .frame(height: 20)
                .background(Theme.trackColor)
                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))

                // Legend
                LazyVGrid(
                    columns: [GridItem(.flexible()), GridItem(.flexible())],
                    spacing: 8
                ) {
                    ForEach(currentSegments) { seg in
                        HStack(spacing: 6) {
                            RoundedRectangle(cornerRadius: 2, style: .continuous)
                                .fill(seg.color)
                                .frame(width: 8, height: 8)
                            Text(seg.label)
                                .font(Theme.captionFont)
                                .foregroundStyle(Theme.textSecondary)
                            Spacer(minLength: 0)
                            Text(ByteFormatter.format(seg.bytes))
                                .font(Theme.smallCaption)
                                .foregroundStyle(Theme.textPrimary)
                                .monospacedDigit()
                        }
                    }
                }

                HStack {
                    Text("Swap used").foregroundStyle(Theme.textSecondary)
                    Spacer()
                    Text(breakdown.swapUsed.map(ByteFormatter.format) ?? "Unavailable")
                        .foregroundStyle(Theme.textPrimary).monospacedDigit()
                }
                .font(Theme.captionFont)
            }
        }
    }
}

// MARK: - Network stats

struct NetworkStatsCard: View {
    let store: MonitorStore

    var body: some View {
        GlassCard {
            VStack(spacing: 14) {
                rateRow(
                    icon: "arrow.down.circle.fill",
                    label: "Download",
                    rate: store.networkPageInRate,
                    peak: store.networkPageInPeak,
                    total: store.networkPageBytesIn,
                    color: Theme.accentTeal
                )
                Rectangle()
                    .fill(Theme.dividerColor)
                    .frame(height: 1)
                rateRow(
                    icon: "arrow.up.circle.fill",
                    label: "Upload",
                    rate: store.networkPageOutRate,
                    peak: store.networkPageOutPeak,
                    total: store.networkPageBytesOut,
                    color: Theme.accentBlue
                )
            }
        }
    }

    private func rateRow(
        icon: String,
        label: String,
        rate: Double,
        peak: Double,
        total: UInt64,
        color: Color
    ) -> some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(color.opacity(0.15))
                    .frame(width: 34, height: 34)
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(color)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                    .font(Theme.rowNameFont)
                    .foregroundStyle(Theme.textPrimary)
                Text(
                    "\(store.networkPeakLabel) \(ByteFormatter.formatRate(peak)) · session \(ByteFormatter.format(total))"
                )
                .font(Theme.smallCaption)
                .foregroundStyle(Theme.textTertiary)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            }
            Spacer()
            Text(ByteFormatter.formatRate(rate))
                .font(Theme.rowValueFont)
                .foregroundStyle(Theme.textPrimary)
                .monospacedDigit()
                .contentTransition(.numericText())
        }
    }
}

// MARK: - Disk throughput

/// Live block-device read/write rates, sampled from the storage drivers.
struct DiskIOCard: View {
    let store: MonitorStore

    var body: some View {
        GlassCard {
            VStack(spacing: 14) {
                rateRow(
                    icon: "arrow.down.doc.fill",
                    label: "Read",
                    rate: store.diskReadRate,
                    peak: store.diskReadPeak,
                    total: store.sessionBytesRead,
                    color: Theme.accentOrange
                )
                Rectangle()
                    .fill(Theme.dividerColor)
                    .frame(height: 1)
                rateRow(
                    icon: "arrow.up.doc.fill",
                    label: "Write",
                    rate: store.diskWriteRate,
                    peak: store.diskWritePeak,
                    total: store.sessionBytesWritten,
                    color: Theme.accentViolet
                )
            }
        }
    }

    private func rateRow(
        icon: String,
        label: String,
        rate: Double,
        peak: Double,
        total: UInt64,
        color: Color
    ) -> some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(color.opacity(0.15))
                    .frame(width: 34, height: 34)
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(color)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                    .font(Theme.rowNameFont)
                    .foregroundStyle(Theme.textPrimary)
                Text("peak \(ByteFormatter.formatRate(peak)) · session \(ByteFormatter.format(total))")
                    .font(Theme.smallCaption)
                    .foregroundStyle(Theme.textTertiary)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            Spacer(minLength: 8)
            Text(ByteFormatter.formatRate(rate))
                .font(Theme.rowValueFont)
                .foregroundStyle(Theme.textPrimary)
                .monospacedDigit()
                .contentTransition(.numericText())
        }
    }
}

// MARK: - System footer

struct SystemFooterCard: View {
    let info: SystemInfo

    var body: some View {
        HStack(spacing: 10) {
            footerItem(icon: "clock", text: info.uptime > 0 ? ByteFormatter.formatUptime(info.uptime) : "—")
            bullet
            footerItem(icon: "square.stack.3d.up", text: info.processCount > 0 ? "\(info.processCount) procs" : "—")
            bullet
            footerItem(icon: thermalIcon, text: thermalLabel)
        }
        .font(Theme.smallCaption)
        .foregroundStyle(Theme.textTertiary)
        .frame(maxWidth: .infinity)
        .padding(.top, 2)
    }

    private var bullet: some View {
        Text("·").opacity(0.5)
    }

    private func footerItem(icon: String, text: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 9, weight: .semibold))
            Text(text)
        }
    }

    private var thermalIcon: String {
        switch info.thermalState {
        case .nominal: return "thermometer.medium"
        case .fair: return "thermometer.medium"
        case .serious: return "thermometer.high"
        case .critical: return "thermometer.high"
        @unknown default: return "thermometer.medium"
        }
    }

    private var thermalLabel: String {
        switch info.thermalState {
        case .nominal: return "Nominal"
        case .fair: return "Warm"
        case .serious: return "Serious"
        case .critical: return "Critical"
        @unknown default: return "Thermal"
        }
    }
}
