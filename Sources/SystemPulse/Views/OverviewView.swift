import SwiftUI

/// A useful landing page, not a second set of independently sampled counters.
struct OverviewView: View {
    let store: MonitorStore
    var preferences: Preferences = .shared
    let onSelect: (MetricTab) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.sectionGap) {
            Nightshift(store: store, showCPU: preferences.isModuleVisible(.cpu), thermal: thermalLabel)
                .help("The desk monitor traces the last 24 CPU samples when CPU is enabled.")

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible())], spacing: 10) {
                if preferences.isModuleVisible(.cpu) {
                    tile(.cpu) {
                        value(store.hasCPUReading ? String(format: "%.0f%%", store.cpuUsage) : "—")
                        detail(store.hasCPUReading ? "\(store.perCoreCPU.count) cores" : "Measuring…")
                    } instrument: {
                        CoreLights(cores: store.hasCPUReading ? store.perCoreCPU : [])
                    }
                    .help("CPU use · one column per core. Open for history and processes.")
                }
                if preferences.isModuleVisible(.memory) {
                    tile(.memory) {
                        value(store.memoryTotal == 0 ? "—" : String(format: "%.0f%%", store.memoryUsage))
                        detail(store.memoryTotal == 0 ? "Measuring…" : ByteFormatter.format(store.memoryUsed))
                    } instrument: {
                        CellBank(
                            fraction: store.memoryTotal == 0 ? 0 : store.memoryUsage / 100,
                            color: Theme.accentViolet, rows: 4, columns: 25)
                    }
                    .help("Memory in use · each block represents 1% of RAM. Open for a breakdown.")
                }
                if preferences.isModuleVisible(.network) {
                    tile(.network) {
                        VStack(alignment: .leading, spacing: 3) {
                            rate("↓", store.netInRate, color: Theme.accentTeal)
                            rate("↑", store.netOutRate, color: Theme.accentBlue)
                        }
                    } instrument: {
                        TrafficLanes(
                            store: store, incoming: store.hasMeasuredNetworkInterval ? store.netInRate : 0,
                            outgoing: store.hasMeasuredNetworkInterval ? store.netOutRate : 0)
                    }
                    .help("Download above, upload below. More lights mean higher transfer rates.")
                }
                if preferences.isModuleVisible(.disk) {
                    tile(.disk) {
                        value(store.diskTotal == 0 ? "—" : ByteFormatter.formatStorage(store.diskFree))
                        detail("free")
                    } instrument: {
                        VStack(spacing: 3) {
                            CellBank(
                                fraction: store.diskTotal == 0 ? 0 : store.diskUsage / 100, color: Theme.accentOrange)
                            detail(store.diskTotal == 0 ? "Measuring…" : String(format: "%.0f%% used", store.diskUsage))
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .help("Home volume · open for volumes, reads, writes and cleanup.")
                }
            }

            if preferences.isModuleVisible(.power) {
                Button {
                    onSelect(.power)
                } label: {
                    GlassCard(padding: 14) {
                        HStack(spacing: 10) {
                            Image(systemName: powerIcon)
                                .foregroundStyle(powerAccent)
                                .font(.title3)
                            VStack(alignment: .leading, spacing: 3) {
                                Text("POWER").font(Theme.console(11, weight: .bold)).tracking(1).foregroundStyle(
                                    powerAccent)
                                Text(powerDetail).font(Theme.captionFont).foregroundStyle(Theme.textSecondary)
                                    .lineLimit(2)
                            }
                            Spacer(minLength: 4)
                            if store.power.hasBattery && store.power.hasChargeReading {
                                CellBank(fraction: store.power.chargePercent / 100, color: powerAccent, columns: 16)
                                    .frame(width: 94, height: 15)
                            }
                            Text(
                                store.power.hasBattery
                                    ? (store.power.hasChargeReading
                                        ? String(format: "%.0f%%", store.power.chargePercent) : "—")
                                    : store.power.stateLabel
                            )
                            .font(Theme.valueFont).monospacedDigit().foregroundStyle(Theme.textPrimary)
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(Theme.textTertiary)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(ConsoleButtonStyle(color: powerAccent))
                .accessibleControlFocus(cornerRadius: Theme.cardCorner)
            }

            if preferences.isModuleVisible(.memory)
                || (preferences.isModuleVisible(.cpu) && store.topProcessName != "—")
            {
                GlassCard(padding: 12) {
                    VStack(spacing: 10) {
                        if store.topProcessName != "—", preferences.isModuleVisible(.cpu) {
                            Button {
                                onSelect(.cpu)
                            } label: {
                                signalRow(
                                    "Top CPU",
                                    value: "\(store.topProcessName)  \(String(format: "%.1f%%", store.topProcessCPU))",
                                    icon: "cpu", color: Theme.accentBlue
                                )
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibleControlFocus(cornerRadius: 6)
                            .help("Open processes. App CPU percentages are per core, so can exceed 100%.")
                        }
                        if preferences.isModuleVisible(.memory) {
                            signalRow(
                                "Memory pressure",
                                value: store.memoryBreakdown.hasReading
                                    ? "\(store.memoryBreakdown.pressure.rawValue) · estimate" : "Sampling…",
                                icon: "memorychip",
                                color: store.memoryBreakdown.hasReading
                                    ? Theme.pressureColor(store.memoryBreakdown.pressure) : Theme.textSecondary)
                        }
                    }
                }
            }
            if preferences.showInsights {
                InsightsCard(
                    insights: store.monitoringInsights(visibleModules: preferences.visibleModules), onSelect: onSelect)
            }
            HStack(spacing: 5) {
                Image(systemName: "lock.shield")
                Text("On your Mac. Only on your Mac.")
            }
            .font(Theme.smallCaption)
            .foregroundStyle(Theme.textSecondary)
            .frame(maxWidth: .infinity)
            .padding(.top, 2)
        }
    }

    private var powerIcon: String {
        guard store.power.hasBattery else { return "powerplug" }
        if store.power.isCharging { return "battery.100percent.bolt" }
        guard store.power.hasChargeReading else { return "battery.0percent" }
        switch store.power.chargePercent {
        case 88...: return "battery.100percent"
        case 63...: return "battery.75percent"
        case 38...: return "battery.50percent"
        case 13...: return "battery.25percent"
        default: return "battery.0percent"
        }
    }

    private var powerAccent: Color {
        guard store.power.hasBattery else {
            return store.power.isPluggedIn ? Theme.accentGreen : Theme.textSecondary
        }
        guard store.power.hasChargeReading else { return Theme.textSecondary }
        if store.power.isCharging || store.power.isPluggedIn { return Theme.accentGreen }
        if store.power.chargePercent <= 10 { return Theme.accentRed }
        if store.power.chargePercent <= 20 { return Theme.accentOrange }
        return Theme.accentGreen
    }

    private var powerDetail: String {
        if store.power.hasBattery {
            let time = store.power.timeRemainingFormatted
            if let watts = store.power.systemPowerWatts, watts.isFinite, watts >= 0 {
                return String(format: "%.1f W · %@", watts, time)
            }
            return time
        }
        return store.power.isPluggedIn ? "No internal battery" : "Power details unavailable"
    }

    private var hasThermalReading: Bool {
        store.isThermalFresh() || store.systemInfo.uptime > 0
    }

    private var thermalLabel: String {
        guard hasThermalReading else { return "Sampling…" }
        switch store.systemInfo.thermalState {
        case .nominal: return "Nominal"
        case .fair: return "Warm"
        case .serious: return "Serious"
        case .critical: return "Critical"
        @unknown default: return "Unavailable"
        }
    }

    private func tile<Reading: View, Instrument: View>(
        _ tab: MetricTab, @ViewBuilder reading: () -> Reading, @ViewBuilder instrument: () -> Instrument
    ) -> some View {
        let color = Theme.accent(for: tab.metric)
        return Button {
            onSelect(tab)
        } label: {
            GlassCard(padding: 12) {
                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 6) {
                        Image(systemName: tab.icon)
                        Text(tab.rawValue.uppercased()).tracking(1)
                        Spacer()
                        Image(systemName: "arrow.up.right").foregroundStyle(Theme.textTertiary)
                    }
                    .font(Theme.console(11, weight: .bold))
                    .foregroundStyle(color)
                    HStack(alignment: .firstTextBaseline, spacing: 6) { reading() }
                        .frame(height: 38)
                    instrument().frame(height: 29)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(ConsoleButtonStyle(color: color))
        .accessibleControlFocus(cornerRadius: Theme.cardCorner)
    }

    private func value(_ text: String) -> some View {
        Text(text).font(Theme.console(23, weight: .bold))
            .foregroundStyle(Theme.textPrimary).lineLimit(1).minimumScaleFactor(0.7)
    }

    private func detail(_ text: String) -> some View {
        Text(text).font(Theme.captionFont).monospacedDigit()
            .foregroundStyle(Theme.textSecondary).lineLimit(1).minimumScaleFactor(0.8)
    }

    private func rate(_ arrow: String, _ rate: Double, color: Color) -> some View {
        let text = store.hasMeasuredNetworkInterval ? ByteFormatter.formatRate(rate) : "—"
        return HStack(spacing: 6) {
            Text(arrow).foregroundStyle(color)
            Text(text).foregroundStyle(Theme.textPrimary)
        }
        .font(Theme.console(14, weight: .semibold))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(arrow == "↓" ? "Download" : "Upload")
        .accessibilityValue(text)
    }

    private func signalRow(_ title: String, value: String, icon: String, color: Color) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon).foregroundStyle(color).frame(width: 16)
            Text(title).foregroundStyle(Theme.textSecondary)
            Spacer(minLength: 4)
            Text(value).foregroundStyle(Theme.textPrimary).lineLimit(1).truncationMode(.middle)
        }
        .font(Theme.captionFont)
    }
}

private struct ConsoleButtonStyle: ButtonStyle {
    let color: Color
    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .overlay {
                RoundedRectangle(cornerRadius: Theme.cardCorner)
                    .strokeBorder(color.opacity(hovered ? 0.85 : 0))
                    .allowsHitTesting(false)
            }
            .opacity(configuration.isPressed ? 0.74 : 1)
            .onHover { hovered = $0 }
            .animation(.easeOut(duration: 0.12), value: hovered)
    }
}
