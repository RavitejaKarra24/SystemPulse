import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Long-term ranking of the apps/processes that used the most CPU, read from the
/// on-device usage log. Answers "what has been keeping my Mac busy (and warm)?"
struct CPUHistoryCard: View {
    let recorder: CPUUsageRecorder
    var preferences: Preferences = .shared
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

    private var exporter: SavePanelSession { SavePanelSession.cpuHistory }

    private static let dayHourFormatter: DateComponentsFormatter = {
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = [.day, .hour]
        formatter.unitsStyle = .abbreviated
        formatter.maximumUnitCount = 2
        return formatter
    }()

    private static let hourMinuteFormatter: DateComponentsFormatter = {
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = [.hour, .minute]
        formatter.unitsStyle = .abbreviated
        formatter.maximumUnitCount = 2
        return formatter
    }()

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
                    if !preferences.recordCPUHistory {
                        Text("Paused")
                            .font(Theme.smallCaption)
                            .foregroundStyle(Theme.accentOrange)
                    }
                    Menu {
                        Button(preferences.recordCPUHistory ? "Pause Recording" : "Resume Recording") {
                            preferences.recordCPUHistory.toggle()
                        }
                        Divider()
                        Button("Export CSV…") { exportCSV() }
                            .disabled(recorder.log.isEmpty || exporter.isPresenting || exporter.isWriting)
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
                    .accessibilityLabel("CPU history options")
                    .help("Pause, export, locate or clear the CPU usage log")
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

                if let error = recorder.lastError {
                    Text(error)
                        .font(Theme.smallCaption)
                        .foregroundStyle(Theme.accentRed)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if summary.rows.isEmpty {
                    Text(
                        recorder.isLoaded
                            ? (preferences.recordCPUHistory
                                ? "No CPU activity logged in this range yet. SystemPulse records it locally while it runs."
                                : "CPU history recording is paused. Resume recording in the menu or Settings to log activity.")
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
                    "Average share of total CPU (all cores = 100%) over the time SystemPulse was running and awake. "
                        + "Stored locally per UTC day for 30 days (top \(CPUUsageLog.entriesPerBucket) entries per completed hour). "
                        + "“When warm” averages only time with an elevated macOS thermal state."
                )
                .font(Theme.smallCaption)
                .foregroundStyle(Theme.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .alert("Clear CPU history?", isPresented: $confirmingClear) {
            Button("Clear History", role: .destructive) {
                recorder.clear { succeeded, error in
                    if succeeded {
                        onResult("CPU history cleared.", false)
                    } else {
                        onResult(error ?? "Could not clear all CPU history files.", true)
                    }
                }
            }
            .keyboardShortcut(DestructiveConfirmationKeyboard.destructiveShortcut)
            Button("Cancel", role: .cancel) {}
                .keyboardShortcut(DestructiveConfirmationKeyboard.cancelShortcut)
        } message: {
            Text("This deletes every logged hour of app and process CPU usage. It cannot be undone.")
        }
    }

    private func exportCSV() {
        let snapshot = recorder.log
        let request = SavePanelSession.Request(
            title: "Export CPU history",
            message:
                "One row per app and process per hour, with average and peak share of total CPU. Includes local app and process paths.",
            prompt: "Export",
            contentType: .commaSeparatedText,
            defaultFilename: "SystemPulse CPU history.csv",
            successMessage: "CPU history exported.",
            failurePrefix: "CPU history was not saved"
        )
        exporter.present(
            request: request,
            write: { destination in
                try Data(snapshot.csv().utf8).write(to: destination, options: .atomic)
            },
            onResult: onResult)
    }

    private func header(showsWarm: Bool) -> some View {
        HStack(spacing: 8) {
            Text(kind == .apps ? "App" : "Process").frame(maxWidth: .infinity, alignment: .leading)
            Text("Avg").frame(width: 54, alignment: .trailing)
            if showsWarm { Text("When warm").frame(width: 64, alignment: .trailing) }
            Text("Peak").frame(width: 48, alignment: .trailing)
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
            Text(Self.percent(row.peakPercent))
                .frame(width: 48, alignment: .trailing)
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
        } else if summary.thermalKnownSeconds > 0 {
            text += " · Mac never reported warm"
        } else {
            text += " · Thermal state unrecorded"
        }
        return text + "."
    }

    static func percent(_ value: Double) -> String {
        guard value.isFinite else { return "—" }
        if value > 0 && value < 0.1 { return "<0.1%" }
        return String(format: "%.1f%%", value)
    }

    static func duration(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "0m" }
        if seconds < 60 { return "<1m" }
        let formatter = seconds >= 86_400 ? dayHourFormatter : hourMinuteFormatter
        return formatter.string(from: seconds) ?? "—"
    }

    private func reveal(_ directory: URL) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        NSWorkspace.shared.activateFileViewerSelecting([directory])
    }
}
