import SwiftUI

/// Measurements always come from the same store as the history below.
struct DistrictHeader: View {
    let store: MonitorStore
    let tab: MetricTab

    // Keep NSImage decoding lazy; a user who never opens a topic doesn't need its bitmap.
    static let artwork: [MetricTab: NSImage] = Dictionary(
        uniqueKeysWithValues: MetricTab.allCases.compactMap { tab in
            guard tab != .overview, let art = image(tab.rawValue.lowercased()) else { return nil }
            return (tab, art)
        })
    static let sky = image("sky")

    private static func image(_ name: String) -> NSImage? {
        Bundle.module.url(forResource: name, withExtension: "jpg", subdirectory: "Art")
            .map(NSImage.init(byReferencing:))
    }

    private var volume: MonitoredVolume? { store.selectedVolume }
    private var total: UInt64? { volume.map(\.totalBytes) ?? (store.diskTotal > 0 ? store.diskTotal : nil) }
    private var free: UInt64? { volume.map(\.availableBytes) ?? (store.diskTotal > 0 ? store.diskFree : nil) }
    private var used: UInt64? {
        guard let total, let free else { return nil }
        return total > free ? total - free : 0
    }
    private var fraction: Double? {
        guard let total, total > 0, let used else { return nil }
        return Double(used) / Double(total)
    }

    private var power: PowerInfo { store.power }
    private var hasLink: Bool {
        store.hasMeasuredNetworkInterval
            && (store.selectedNetworkInterfaceID == nil || store.selectedNetworkInterface != nil)
    }

    /// Relative speeds, not measured fan RPM or individual packets.
    private var tempo: Float {
        switch tab {
        case .overview: return 1
        case .cpu: return store.hasCPUReading ? 0.65 + Float(store.cpuUsage) / 55 : 0.6
        case .memory: return store.memoryBreakdown.hasReading ? 0.55 + Float(store.memoryUsage) / 115 : 0.55
        case .network:
            let rate = hasLink ? store.networkPageInRate + store.networkPageOutRate : 0
            return 0.5 + Float(TrafficLanes.lights(rate)) / 6
        case .disk:
            let rate = store.hasMeasuredDiskIOInterval ? store.diskReadRate + store.diskWriteRate : 0
            return 0.6 + Float(TrafficLanes.lights(rate)) / 7
        case .power: return power.isCharging ? 1.6 : power.lowPowerModeEnabled == true ? 0.55 : 1
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .leading) {
                if let art = Self.artwork[tab] {
                    Image(nsImage: art).resizable().accessibilityHidden(true)
                    MotionGate(store: store, scene: .district(tab), tempo: tempo)
                }
                LinearGradient(
                    stops: [
                        .init(color: .black.opacity(0.22), location: 0),
                        .init(color: .black.opacity(0.42), location: 0.30),
                        .init(color: .clear, location: 0.44),
                    ], startPoint: .leading, endPoint: .trailing)
                // The type is always on dark artwork, including in light appearance.
                readout
                    .frame(width: 136, alignment: .leading)
                    .padding(.leading, 14)
                    .environment(\.colorScheme, .dark)
            }
            .frame(height: 143)
            .background(Color.black)

            HStack(alignment: .top, spacing: 8) { instruments }
                .padding(.horizontal, 12)
                .padding(.vertical, 11)
                .background(Theme.accent(for: tab.metric).opacity(0.045))
        }
        .background(Theme.cardFill)
        .clipShape(RoundedRectangle(cornerRadius: Theme.cardCorner))
        .overlay(RoundedRectangle(cornerRadius: Theme.cardCorner).strokeBorder(Theme.cardStroke))
    }

    private var readout: some View {
        VStack(alignment: .leading, spacing: 7) {
            switch tab {
            case .overview: EmptyView()
            case .cpu:
                headline("CPU usage", store.hasCPUReading ? percent(store.cpuUsage) : "—")
                if store.hasCPUReading {
                    CoreLights(cores: store.perCoreCPU, spectrum: true).frame(height: 26)
                    Text("\(store.perCoreCPU.count) cores")
                } else {
                    Text("Sampling…")
                }
            case .memory:
                headline("RAM in use", store.memoryBreakdown.hasReading ? percent(store.memoryUsage) : "—")
                if store.memoryBreakdown.hasReading {
                    CellBank(fraction: store.memoryUsage / 100, color: Theme.pink, rows: 4, columns: 25).frame(
                        height: 22)
                    Text("\(ByteFormatter.format(store.memoryUsed)) / \(ByteFormatter.format(store.memoryTotal))")
                } else {
                    Text("Sampling…")
                }
            case .network:
                Text("> TRANSFER").tracking(1).foregroundStyle(Theme.accentTeal)
                transfer("arrow.down", "Download", store.networkPageInRate, Theme.accentTeal)
                transfer("arrow.up", "Upload", store.networkPageOutRate, Theme.accentBlue)
                TrafficLanes(
                    store: store, incoming: hasLink ? store.networkPageInRate : 0,
                    outgoing: hasLink ? store.networkPageOutRate : 0
                ).frame(height: 16)
            case .disk:
                headline("Disk used", fraction.map { percent($0 * 100) } ?? "—")
                CellBank(fraction: fraction ?? 0, color: Theme.accentOrange, columns: 24).frame(height: 12)
                Text(volume?.name ?? "Home volume").truncationMode(.middle)
            case .power:
                headline(
                    power.hasBattery ? "Battery" : "Source",
                    power.hasBattery
                        ? (power.hasChargeReading ? percent(power.chargePercent) : "—") : power.stateLabel)
                if power.hasBattery {
                    if power.hasChargeReading {
                        CellBank(fraction: power.chargePercent / 100, color: chargeColor, columns: 20).frame(height: 12)
                    }
                    Text(power.stateLabel)
                    Text(power.timeRemainingFormatted).foregroundStyle(Theme.accentYellow)
                }
            }
        }
        .font(Theme.console(11, weight: .semibold))
        .foregroundStyle(.white)
        .lineLimit(1).minimumScaleFactor(0.78)
    }

    private var chargeColor: Color {
        if power.isCharging || power.isPluggedIn { return Theme.accentGreen }
        return power.chargePercent <= 10
            ? Theme.accentRed : power.chargePercent <= 20 ? Theme.accentOrange : Theme.accentGreen
    }

    private func headline(_ label: String, _ reading: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("> \(label.uppercased())").tracking(1).foregroundStyle(Theme.accent(for: tab.metric))
            Text(reading).font(Theme.console(28, weight: .bold))
        }
    }

    private func transfer(_ icon: String, _ label: String, _ value: Double, _ color: Color) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon).foregroundStyle(color).accessibilityLabel(label)
            Text(hasLink ? ByteFormatter.formatRate(value) : "—")
        }.font(Theme.console(16, weight: .bold))
    }

    private func percent(_ value: Double) -> String { String(format: "%.0f%%", value) }

    @ViewBuilder private var instruments: some View {
        switch tab {
        case .overview: EmptyView()
        case .cpu:
            instrument(
                "arrow.up.to.line", "Peak", store.hasCPUReading ? percent(store.cpuPeak) : "—", Theme.accentOrange)
            instrument(
                "waveform.path.ecg", "Load 1/5/15m",
                store.systemInfo.uptime > 0
                    ? String(
                        format: "%.2f %.2f %.2f", store.systemInfo.loadAverage1, store.systemInfo.loadAverage5,
                        store.systemInfo.loadAverage15) : "—",
                Theme.accentTeal
            )
            .help("CPU load averages over 1, 5 and 15 minutes")
            instrument(
                "cpu", "Top CPU",
                store.topProcessName == "—"
                    ? "—" : "\(store.topProcessName) \(String(format: "%.1f%%", store.topProcessCPU))", Theme.accentBlue
            )
            .help(
                store.topProcessName == "—"
                    ? "Sampling…" : String(format: "%@ · %.1f%% of one core", store.topProcessName, store.topProcessCPU)
            )
        case .memory:
            let ram = store.memoryBreakdown
            instrument(
                "gauge.with.dots.needle.33percent", "Est. pressure", ram.hasReading ? ram.pressure.rawValue : "—",
                ram.hasReading ? Theme.pressureColor(ram.pressure) : Theme.textSecondary)
            instrument("pin.fill", "Wired", ram.hasReading ? ByteFormatter.format(ram.wired) : "—", Theme.accentViolet)
            instrument(
                "arrow.down.right.and.arrow.up.left", "Compressed",
                ram.hasReading ? ByteFormatter.format(ram.compressed) : "—", Theme.pink)
        case .network:
            instrument(
                "arrow.down", "\(store.networkPeakLabel) down",
                hasLink ? ByteFormatter.formatRate(store.networkPageInPeak) : "—", Theme.accentTeal)
            instrument(
                "arrow.up", "\(store.networkPeakLabel) up",
                hasLink ? ByteFormatter.formatRate(store.networkPageOutPeak) : "—", Theme.accentBlue)
            instrument(
                "arrow.left.arrow.right", "Session", ByteFormatter.format(store.networkPageTotalBytes), Theme.pink)
        case .disk:
            instrument("internaldrive", "Capacity", total.map(ByteFormatter.formatStorage) ?? "—", Theme.accentBlue)
            instrument(
                "square.stack.3d.up.fill", "Est. used", used.map(ByteFormatter.formatStorage) ?? "—", Theme.accentOrange
            )
            instrument("square.dashed", "Available", free.map(ByteFormatter.formatStorage) ?? "—", Theme.accentTeal)
        case .power:
            instrument(
                "bolt.fill", "Draw", power.systemPowerWatts.map { String(format: "%.1f W", $0) } ?? "—",
                Theme.accentYellow)
            instrument(
                "bolt.badge.clock", "Peak",
                store.powerDrawPeak > 0 ? String(format: "%.1f W", store.powerDrawPeak) : "—", Theme.accentOrange)
            if power.hasBattery {
                let health = power.healthPercent > 0 ? percent(min(100, power.healthPercent)) : "—"
                let cycles = power.hasCycleCountReading ? "\(power.cycleCount) cycles" : "— cycles"
                instrument(
                    "heart.fill", "Health", "\(health) · \(cycles)",
                    power.isHealthy ? Theme.accentGreen : Theme.accentOrange)
            } else {
                instrument("powerplug", "Adapter", power.adapterWatts.map { "\($0) W" } ?? "—", Theme.accentGreen)
            }
        }
    }

    private func instrument(_ icon: String, _ title: String, _ value: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Image(systemName: icon).foregroundStyle(color)
                Text(title.uppercased()).foregroundStyle(Theme.textSecondary)
            }.font(Theme.console(10, weight: .semibold))
            Text(value).font(Theme.console(13, weight: .bold)).foregroundStyle(color)
                .truncationMode(.middle)
        }
        .lineLimit(1).minimumScaleFactor(0.78)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
