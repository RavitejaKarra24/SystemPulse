import AppKit
import SwiftUI

struct DetailHeader: View {
    let title: String
    let onBack: () -> Void

    @State private var backHovered = false

    var body: some View {
        HStack {
            Button(action: onBack) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                    .frame(width: 30, height: 30)
                    .background(
                        Circle()
                            .fill(backHovered ? Theme.rowHover : Theme.insetFill)
                            .overlay(Circle().strokeBorder(Theme.insetStroke, lineWidth: 1))
                    )
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .onHover { backHovered = $0 }
            .accessibleControlFocus(cornerRadius: 15)
            .accessibilityLabel("Back")
            .help("Back (Esc when not editing text)")
            // RootView alone routes Escape; a window-wide key equivalent
            // would bypass its text-editor and assistive-modifier guards.

            Spacer()

            Text(title)
                .font(Theme.titleFont)
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(1)

            Spacer()

            Color.clear.frame(width: 30, height: 30)
        }
    }
}

/// Drill-in detail screen for a single process group — history graph, bundle
/// metadata, process hierarchy, and Quit / Force Quit actions.
struct ProcessDetailView: View {
    let store: MonitorStore
    let groupId: String
    let onBack: () -> Void

    @State private var tab: MetricTab
    @State private var cpuHistory: [Double] = []
    @State private var memHistory: [Double] = []
    @State private var forceQuitTarget: ProcessActionTarget?

    init(store: MonitorStore, groupId: String, initialTab: MetricTab = .cpu, onBack: @escaping () -> Void) {
        self.store = store
        self.groupId = groupId
        self.onBack = onBack
        _tab = State(initialValue: initialTab == .memory ? .memory : .cpu)
    }

    @MainActor
    private var group: ProcessGroup? {
        store.processGroups.first { $0.id == groupId }
    }

    private var activeMetric: Theme.MetricType {
        tab == .memory ? .memory : .cpu
    }

    private func orderedProcesses(in group: ProcessGroup) -> [ProcessStat] {
        guard tab == .memory else { return group.processes }
        return group.processes.sorted {
            $0.memory != $1.memory ? $0.memory > $1.memory : $0.cpu > $1.cpu
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            DetailHeader(title: group?.name ?? "Process", onBack: onBack)
                .padding(.horizontal, Theme.outerPadding)
                .padding(.top, 16)
                .padding(.bottom, 12)

            ScrollView {
                VStack(alignment: .leading, spacing: Theme.sectionGap) {
                    HStack(spacing: 3) {
                        ForEach([MetricTab.cpu, .memory], id: \.self) { t in
                            let isActive = t == tab
                            Button {
                                tab = t
                            } label: {
                                Text(t.rawValue)
                                    .font(Theme.tabFont)
                                    .foregroundStyle(isActive ? Theme.textPrimary : Theme.textSecondary)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 8)
                                    .background {
                                        if isActive {
                                            Capsule()
                                                .fill(Theme.rowHover)
                                                .overlay(Capsule().strokeBorder(Theme.insetStroke, lineWidth: 1))
                                        }
                                    }
                                    .contentShape(Capsule())
                            }
                            .buttonStyle(.plain)
                            .accessibleControlFocus(cornerRadius: 14)
                            .accessibilityAddTraits(isActive ? .isSelected : [])
                        }
                    }
                    .padding(4)
                    .background(
                        ZStack {
                            Capsule().fill(Theme.insetFill)
                            Capsule().strokeBorder(Theme.insetStroke, lineWidth: 1)
                        }
                    )

                    GraphCard(
                        history: tab == .memory ? memHistory : cpuHistory,
                        metric: activeMetric,
                        formatter: {
                            tab == .memory ? ByteFormatter.formatBytes($0) : String(format: "%.0f%%", $0)
                        },
                        height: 120
                    )
                    .id(tab)

                    if let group {
                        let representative = group.representativeProcess ?? group.main
                        HStack(spacing: 12) {
                            ProcessIconView(group: group, size: 40)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(group.name)
                                    .font(Theme.valueFont)
                                    .foregroundStyle(Theme.textPrimary)
                                if let bundleId = representative?.bundleIdentifier {
                                    Text(bundleId)
                                        .font(Theme.captionFont)
                                        .foregroundStyle(Theme.textTertiary)
                                        .textSelection(.enabled)
                                } else if let representative {
                                    Text("pid \(representative.id)")
                                        .font(Theme.captionFont)
                                        .foregroundStyle(Theme.textTertiary)
                                        .monospacedDigit()
                                }
                            }
                            Spacer()

                            VStack(alignment: .trailing, spacing: 2) {
                                Text(
                                    tab == .memory
                                        ? ByteFormatter.format(group.totalMemory)
                                        : String(format: "%.2f%%", group.totalCPU)
                                )
                                .font(Theme.valueFont)
                                .foregroundStyle(Theme.accent(for: activeMetric))
                                .monospacedDigit()
                                .contentTransition(.numericText())
                                Text("\(group.processes.count) proc · \(group.totalThreads) thr")
                                    .font(Theme.smallCaption)
                                    .foregroundStyle(Theme.textTertiary)
                            }
                        }

                        if let start = representative?.startDate
                            ?? representative.flatMap({ store.startDate(forPid: $0.id) })
                        {
                            HStack(spacing: 16) {
                                LabeledInfoRow(label: "Started at", value: Self.dateFormatter.string(from: start))
                                LabeledInfoRow(
                                    label: "Running for",
                                    value: ByteFormatter.formatUptime(Date().timeIntervalSince(start))
                                )
                            }
                        }

                        if let bundlePath = representative?.bundlePath ?? representative?.executablePath,
                            !bundlePath.isEmpty
                        {
                            HStack(alignment: .top) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(representative?.bundlePath != nil ? "Bundle path" : "Executable")
                                        .font(Theme.smallCaption)
                                        .foregroundStyle(Theme.textTertiary)
                                    Text(bundlePath)
                                        .font(Theme.captionFont)
                                        .foregroundStyle(Theme.textPrimary)
                                        .lineLimit(2)
                                        .truncationMode(.middle)
                                        .textSelection(.enabled)
                                }
                                Spacer()
                                Button {
                                    store.copyPath(bundlePath)
                                } label: {
                                    Image(systemName: "doc.on.doc")
                                        .font(.system(size: 11))
                                        .foregroundStyle(Theme.textSecondary)
                                        .frame(width: 28, height: 28)
                                        .background(Circle().fill(Theme.insetFill))
                                        .contentShape(Circle())
                                }
                                .buttonStyle(.plain)
                                .accessibleControlFocus(cornerRadius: 14)
                                .accessibilityLabel("Copy path")
                                .help("Copy path")
                            }
                        }

                        let processes = orderedProcesses(in: group)
                        VStack(alignment: .leading, spacing: 8) {
                            SectionLabel(text: "Process hierarchy", trailing: "\(processes.count)")

                            VStack(spacing: 0) {
                                ForEach(Array(processes.enumerated()), id: \.element.id) { index, proc in
                                    VStack(spacing: 0) {
                                        if index > 0 {
                                            Rectangle()
                                                .fill(Theme.dividerColor)
                                                .frame(height: 1)
                                        }
                                        HStack(spacing: 8) {
                                            Circle()
                                                .fill(Theme.accent(for: activeMetric).opacity(0.55))
                                                .frame(width: 5, height: 5)
                                            VStack(alignment: .leading, spacing: 1) {
                                                Text(proc.name)
                                                    .font(Theme.captionFont)
                                                    .foregroundStyle(Theme.textPrimary)
                                                    .lineLimit(1)
                                                Text(
                                                    "pid \(proc.id) · \(proc.threadCount) thread\(proc.threadCount == 1 ? "" : "s")"
                                                )
                                                .font(Theme.smallCaption)
                                                .foregroundStyle(Theme.textTertiary)
                                                .monospacedDigit()
                                            }
                                            Spacer()
                                            Text(tab == .memory ? proc.memoryFormatted : proc.cpuFormatted)
                                                .font(Theme.smallCaption)
                                                .foregroundStyle(Theme.textSecondary)
                                                .monospacedDigit()
                                        }
                                        .padding(.vertical, 7)
                                        .contextMenu {
                                            let target = ProcessActionTarget.process(proc, in: group)
                                            Button("Quit") { target.quit(using: store, force: false) }
                                                .disabled(!target.isAllowed)
                                            Button("Force Quit…", role: .destructive) { forceQuitTarget = target }
                                                .disabled(!target.isAllowed)
                                            Button("Copy PID") { store.copyPID(proc.id) }
                                        }
                                    }
                                }
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .insetSurface(cornerRadius: 12)
                        }

                        let target = ProcessActionTarget.group(group)
                        HStack(spacing: 10) {
                            OutlinePillButton(title: "Force Quit…") {
                                forceQuitTarget = target
                            }
                            .disabled(!target.isAllowed)
                            FilledPillButton(title: "Quit", color: Theme.accent(for: activeMetric)) {
                                target.quit(using: store, force: false)
                            }
                            .disabled(!target.isAllowed)
                        }

                        if !target.isAllowed {
                            Text(
                                group.isSystemGroup
                                    ? "System processes cannot be quit here."
                                    : "SystemPulse cannot quit its own process group."
                            )
                            .font(Theme.captionFont)
                            .foregroundStyle(Theme.textSecondary)
                        }

                        if !group.isSystemGroup {
                            Button {
                                store.revealProcess(group)
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: "folder")
                                    Text("Reveal in Finder")
                                }
                                .font(Theme.captionFont)
                                .foregroundStyle(Theme.textSecondary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 6)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibleControlFocus()
                        }
                    } else {
                        VStack(spacing: 8) {
                            Image(systemName: "moon.zzz")
                                .font(.system(size: 22))
                                .foregroundStyle(Theme.textTertiary)
                            Text("Process has exited.")
                                .font(Theme.captionFont)
                                .foregroundStyle(Theme.textTertiary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 24)
                    }
                }
                .padding(.horizontal, Theme.outerPadding)
                .padding(.bottom, Theme.outerPadding)
            }
        }
        .frame(width: Theme.popoverWidth)
        .onChange(of: store.processSampleRevision) { _, _ in recordSample() }
        .onAppear { recordSample() }
        .processForceQuitConfirmation(store: store, target: $forceQuitTarget)
    }

    @MainActor
    private func recordSample() {
        guard let group else { return }
        cpuHistory.append(group.totalCPU)
        memHistory.append(Double(group.totalMemory))
        if cpuHistory.count > MonitorStore.historyLimit { cpuHistory.removeFirst() }
        if memHistory.count > MonitorStore.historyLimit { memHistory.removeFirst() }
    }

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .medium
        return f
    }()
}

struct LabeledInfoRow: View {
    let label: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(Theme.smallCaption)
                .foregroundStyle(Theme.textTertiary)
            Text(value)
                .font(Theme.captionFont)
                .foregroundStyle(Theme.textPrimary)
                .textSelection(.enabled)
        }
    }
}
