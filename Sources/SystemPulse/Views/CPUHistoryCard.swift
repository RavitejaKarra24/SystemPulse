import AppKit
import Observation
import SwiftUI
import UniformTypeIdentifiers

/// Long-term ranking of the apps/processes that used the most CPU, read from the
/// on-device usage log. Answers "what has been keeping my Mac busy (and warm)?"
struct CPUHistoryCard: View {
    let recorder: CPUUsageRecorder
    let onResult: (String, Bool) -> Void

    enum Range: String, CaseIterable, Identifiable {
        case day = "24 h"
        case week = "7 days"
        case twoWeeks = "14 days"
        case month = "30 days"
        var id: String { rawValue }
        var seconds: TimeInterval {
            switch self {
            case .day: 86_400
            case .week: 7 * 86_400
            case .twoWeeks: 14 * 86_400
            case .month: 30 * 86_400
            }
        }
    }

    @State private var range: Range = .week
    @State private var kind: CPUUsageLog.Kind = .apps
    @State private var confirmingClear = false
    @State private var exporter = CPUUsageExportSession.shared

    var body: some View {
        let summary = recorder.log.summary(kind, since: Date().addingTimeInterval(-range.seconds))
        let maxAverage = max(summary.rows.first?.averagePercent ?? 0, 0.001)
        GlassCard(padding: 12) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("CPU history")
                        .font(Theme.captionFont)
                        .foregroundStyle(Theme.textSecondary)
                    Spacer()
                    Menu {
                        Button("Export CSV…") { exporter.present(log: recorder.log, onResult: onResult) }
                            .disabled(recorder.log.isEmpty || exporter.isPresenting)
                        if let directory = recorder.directory {
                            Button("Show Log Files in Finder") { reveal(directory) }
                        }
                        Divider()
                        Button("Clear History…", role: .destructive) { confirmingClear = true }
                            .disabled(recorder.log.isEmpty || !recorder.isLoaded)
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("Export, locate or clear the CPU usage log")
                }

                Picker("Time range", selection: $range) {
                    ForEach(Range.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                Picker("Group by", selection: $kind) {
                    ForEach(CPUUsageLog.Kind.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                Text(coverage(summary))
                    .font(Theme.smallCaption)
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                if summary.rows.isEmpty {
                    Text(
                        recorder.isLoaded
                            ? "No CPU activity logged in this range yet. SystemPulse records it while it runs."
                            : "Loading saved history…"
                    )
                    .font(Theme.captionFont)
                    .foregroundStyle(Theme.textTertiary)
                    .frame(maxWidth: .infinity, minHeight: 60)
                } else {
                    header(showsWarm: summary.warmSeconds > 0)
                    VStack(spacing: 0) {
                        ForEach(Array(summary.rows.enumerated()), id: \.element.id) { index, row in
                            if index > 0 {
                                Rectangle().fill(Theme.dividerColor).frame(height: 1)
                            }
                            rowView(row, maxAverage: maxAverage, showsWarm: summary.warmSeconds > 0)
                        }
                    }
                }

                Text(
                    "Average share of total CPU (all cores = 100%) over the time SystemPulse was running and the Mac was awake. "
                        + "“When warm” averages only the time macOS reported an elevated thermal state."
                )
                .font(Theme.smallCaption)
                .foregroundStyle(Theme.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .alert("Clear CPU history?", isPresented: $confirmingClear) {
            Button("Clear History", role: .destructive) {
                recorder.clear()
                onResult("CPU history cleared.", false)
            }
            .keyboardShortcut(DestructiveConfirmationKeyboard.destructiveShortcut)
            Button("Cancel", role: .cancel) {}
                .keyboardShortcut(DestructiveConfirmationKeyboard.cancelShortcut)
        } message: {
            Text("This deletes every logged hour of app and process CPU usage. It cannot be undone.")
        }
    }

    private func header(showsWarm: Bool) -> some View {
        HStack(spacing: 8) {
            Text(kind == .apps ? "App" : "Process").frame(maxWidth: .infinity, alignment: .leading)
            Text("Avg").frame(width: 54, alignment: .trailing)
            if showsWarm { Text("When warm").frame(width: 64, alignment: .trailing) }
            Text("Peak").frame(width: 44, alignment: .trailing)
        }
        .font(Theme.smallCaption)
        .foregroundStyle(Theme.textTertiary)
    }

    private func rowView(_ row: CPUUsageLog.Row, maxAverage: Double, showsWarm: Bool) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                Text(row.name)
                    .font(Theme.rowNameFont)
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                GeometryReader { proxy in
                    Capsule()
                        .fill(Theme.accent(for: .cpu).opacity(0.85))
                        .frame(width: max(2, proxy.size.width * min(1, row.averagePercent / maxAverage)))
                }
                .frame(height: 3)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(Self.percent(row.averagePercent))
                .frame(width: 54, alignment: .trailing)
                .font(Theme.rowValueFont)
            if showsWarm {
                Text(row.warmAveragePercent.map(Self.percent) ?? "—")
                    .frame(width: 64, alignment: .trailing)
                    .font(Theme.rowValueFont)
                    .foregroundStyle(Theme.accentOrange)
            }
            Text(String(format: "%.0f%%", row.peakPercent))
                .frame(width: 44, alignment: .trailing)
                .font(Theme.captionFont)
                .foregroundStyle(Theme.textSecondary)
        }
        .monospacedDigit()
        .padding(.vertical, 7)
        .help(row.id == "system" ? "Processes outside an app bundle" : row.id)
        .accessibilityElement(children: .combine)
    }

    private func coverage(_ summary: CPUUsageLog.Summary) -> String {
        guard summary.loggedSeconds > 0 else { return "Nothing logged in this range yet." }
        var text = "Logged \(Self.duration(summary.loggedSeconds)) of activity in this range"
        if summary.warmSeconds > 0 {
            text += " · Mac warm \(Self.percent(summary.warmFraction * 100)) of that time"
        } else {
            text += " · Mac never reported warm"
        }
        return text + "."
    }

    static func percent(_ value: Double) -> String {
        guard value.isFinite else { return "—" }
        if value > 0 && value < 0.1 { return "<0.1%" }
        return String(format: "%.1f%%", value)
    }

    static func duration(_ seconds: Double) -> String {
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = seconds >= 86_400 ? [.day, .hour] : [.hour, .minute]
        formatter.unitsStyle = .abbreviated
        formatter.maximumUnitCount = 2
        return formatter.string(from: max(60, seconds)) ?? "—"
    }

    private func reveal(_ directory: URL) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        NSWorkspace.shared.activateFileViewerSelecting([directory])
    }
}

/// App-lifetime owner of the save panel; closing the popover must not drop it.
@Observable
@MainActor
private final class CPUUsageExportSession {
    static let shared = CPUUsageExportSession()
    private(set) var isPresenting = false
    @ObservationIgnored private var panel: NSSavePanel?

    func present(log: CPUUsageLog, onResult: @escaping (String, Bool) -> Void) {
        guard !isPresenting else { return }
        isPresenting = true
        let panel = NSSavePanel()
        self.panel = panel
        panel.title = "Export CPU history"
        panel.message = "One row per app and process per hour, with average and peak share of total CPU."
        panel.prompt = "Export"
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = "SystemPulse CPU history.csv"
        DispatchQueue.main.async { [self] in
            NSApp.activate()
            panel.begin { [self] response in
                guard response == .OK, let destination = panel.url else {
                    self.finish()
                    return
                }
                Task { [self] in
                    do {
                        try await Task.detached(priority: .userInitiated) {
                            try Data(log.csv().utf8).write(to: destination, options: .atomic)
                        }.value
                        self.finish()
                        onResult("CPU history exported.", false)
                    } catch {
                        self.finish()
                        onResult("CPU history was not saved: \(error.localizedDescription)", true)
                        NSApp.activate()
                        _ = NSApp.presentError(error)
                    }
                }
            }
        }
    }

    private func finish() {
        panel = nil
        isPresenting = false
    }
}
