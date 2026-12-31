import SwiftUI

// MARK: - Battery health

struct BatteryHealthCard: View {
    let power: PowerInfo

    private var healthFraction: CGFloat? {
        guard power.healthPercent.isFinite, power.healthPercent > 0 else { return nil }
        return CGFloat(min(1, max(0, power.healthPercent / 100)))
    }

    private var condition: String {
        power.condition.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var healthStatus: String {
        if condition.caseInsensitiveCompare("Normal") == .orderedSame {
            guard let healthFraction else { return "Unknown" }
            return healthFraction < 0.8 ? "Reduced capacity" : condition
        }
        return condition.isEmpty ? "Unknown" : condition
    }

    private var healthColor: Color {
        let isNormal = condition.caseInsensitiveCompare("Normal") == .orderedSame
        if !condition.isEmpty && !isNormal { return Theme.accentOrange }
        guard let healthFraction else { return Theme.textSecondary }
        return healthFraction >= 0.8 ? Theme.accentGreen : Theme.accentOrange
    }

    var body: some View {
        GlassCard(padding: 14) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    SectionLabel(text: "Battery Health")
                    HStack(spacing: 5) {
                        Circle()
                            .fill(healthColor)
                            .frame(width: 6, height: 6)
                        Text(healthStatus)
                            .font(Theme.smallCaption)
                            .foregroundStyle(healthColor)
                    }
                }

                if let healthFraction {
                    VStack(alignment: .leading, spacing: 6) {
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Theme.trackColor)
                                Capsule()
                                    .fill(healthColor)
                                    .frame(width: geo.size.width * healthFraction)
                            }
                        }
                        .frame(height: 6)
                        .animation(Theme.smoothSpring, value: healthFraction)

                        Text(String(format: "%.0f%% of design capacity", Double(healthFraction) * 100))
                            .font(Theme.smallCaption)
                            .foregroundStyle(Theme.textTertiary)
                    }
                } else {
                    Text("Capacity health unavailable")
                        .font(Theme.smallCaption)
                        .foregroundStyle(Theme.textSecondary)
                }

                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                    detailRow("Cycles", cycleText)
                    detailRow("Capacity", capacityText)
                    if let temp = power.temperatureC, temp.isFinite {
                        detailRow("Battery temperature", String(format: "%.1f °C", temp))
                    }
                    if let flow = power.batteryPowerWatts, flow.isFinite, abs(flow) >= 0.05 {
                        detailRow(
                            flow > 0 ? "Charging at" : "Discharging at",
                            String(format: "%.1f W", abs(flow)))
                    }
                }
            }
        }

    }

    private var cycleText: String {
        guard power.hasCycleCountReading else { return "Unavailable" }
        guard power.designCycleCount > 0 else { return "\(power.cycleCount)" }
        return "\(power.cycleCount) of \(power.designCycleCount)"
    }

    private var capacityText: String {
        guard power.fullChargeCapacity > 0, power.designCapacity > 0 else { return "Unavailable" }
        return "\(power.fullChargeCapacity) / \(power.designCapacity) mAh"
    }

    private func detailRow(_ label: String, _ value: String) -> some View {
        HStack(spacing: 6) {
            Text(label)
                .font(Theme.captionFont)
                .foregroundStyle(Theme.textSecondary)
            Spacer(minLength: 0)
            Text(value)
                .font(Theme.smallCaption)
                .foregroundStyle(Theme.textPrimary)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
    }
}

// MARK: - Adapter and draw

struct PowerDrawCard: View {
    let power: PowerInfo

    private var systemPower: Double? {
        guard let watts = power.systemPowerWatts, watts.isFinite, watts >= 0 else { return nil }
        return watts
    }

    var body: some View {
        GlassCard {
            VStack(spacing: 14) {
                row(
                    icon: "bolt.circle.fill",
                    label: "Whole-Machine Power",
                    detail: systemPower == nil ? "Telemetry unavailable on this Mac" : "Reported by macOS telemetry",
                    value: systemPower.map { String(format: "%.1f W", $0) } ?? "Unavailable",
                    color: systemPower == nil ? Theme.textSecondary : Theme.accentYellow
                )
                Rectangle()
                    .fill(Theme.dividerColor)
                    .frame(height: 1)
                row(
                    icon: power.isPluggedIn ? "powerplug.fill" : "powerplug",
                    label: adapterLabel,
                    detail: power.isPluggedIn ? "connected" : "not connected",
                    value: power.adapterWatts.map { "\($0) W" } ?? "—",
                    color: power.isPluggedIn ? Theme.accentGreen : Theme.textTertiary
                )
            }
        }

    }

    private var adapterLabel: String {
        guard let name = power.adapterName, !name.isEmpty else { return "Power Adapter" }
        return name.trimmingCharacters(in: .whitespaces)
    }

    private func row(
        icon: String,
        label: String,
        detail: String,
        value: String,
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
                    .lineLimit(1)
                Text(detail)
                    .font(Theme.smallCaption)
                    .foregroundStyle(Theme.textTertiary)
            }
            Spacer(minLength: 8)
            Text(value)
                .font(Theme.rowValueFont)
                .foregroundStyle(Theme.textPrimary)
                .monospacedDigit()
                .contentTransition(.numericText())
        }
    }
}

// MARK: - Desktop / no-battery state

struct NoBatteryCard: View {
    let power: PowerInfo

    var body: some View {
        GlassCard(padding: 20) {
            VStack(spacing: 10) {
                Image(systemName: "powerplug.fill")
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(power.isPluggedIn ? Theme.accentGreen : Theme.textSecondary)
                Text(power.isPluggedIn ? "Running on AC power" : "No internal battery detected")
                    .font(Theme.rowNameFont)
                    .foregroundStyle(Theme.textPrimary)
                Text("Battery telemetry is unavailable on this Mac.")
                    .font(Theme.captionFont)
                    .foregroundStyle(Theme.textTertiary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
        }
    }
}
