import SwiftUI

enum MetricTab: String, CaseIterable, Identifiable, Sendable {
    case overview = "Overview"
    case cpu = "CPU"
    case memory = "Memory"
    case network = "Network"
    case disk = "Disk"
    case power = "Power"

    var id: String { rawValue }

    var metric: Theme.MetricType {
        switch self {
        case .overview, .cpu: return .cpu
        case .memory: return .memory
        case .network: return .network
        case .disk: return .disk
        case .power: return .power
        }
    }

    var icon: String {
        switch self {
        case .overview: return "square.grid.2x2"
        case .cpu: return "cpu"
        case .memory: return "memorychip"
        case .network: return "network"
        case .disk: return "internaldrive"
        case .power: return "bolt.fill"
        }
    }

    var keyEquivalent: String {
        switch self {
        case .overview: return "0"
        case .cpu: return "1"
        case .memory: return "2"
        case .network: return "3"
        case .disk: return "4"
        case .power: return "5"
        }
    }
}

/// Stable topic navigation; the selected surface stays quiet as metrics update.
struct TabPillBar: View {
    @Binding var selection: MetricTab
    var topics: [MetricTab] = MetricTab.allCases

    var body: some View {
        HStack(spacing: 3) {
            ForEach(topics) { tab in
                let isActive = tab == selection
                let tint = tab == .overview ? Theme.accentTeal : Theme.accent(for: tab.metric)
                Button {
                    selection = tab
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: tab.icon)
                            .font(.system(size: 13, weight: .medium))
                        Text(tab.rawValue)
                            .font(Theme.tabFont)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .foregroundStyle(isActive ? tint : Theme.textSecondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .background {
                        if isActive {
                            RoundedRectangle(cornerRadius: 7)
                                .fill(tint.opacity(0.11))
                                .overlay(alignment: .bottom) {
                                    Capsule().fill(tint).frame(width: 26, height: 2)
                                }
                                .matchedGeometryEffect(id: "tab-pill", in: tabNamespace, isSource: true)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibleControlFocus(cornerRadius: 9)
                .accessibilityAddTraits(isActive ? .isSelected : [])
                .help("\(tab.rawValue) (press \(tab.keyEquivalent) when not editing text)")
            }
        }
        .padding(2)
        .background(Theme.insetFill, in: RoundedRectangle(cornerRadius: 9))
        .animation(Theme.quickSpring, value: selection)
    }

    @Namespace private var tabNamespace
}
