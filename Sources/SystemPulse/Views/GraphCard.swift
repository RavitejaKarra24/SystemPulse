import SwiftUI

/// Bounded, inspectable history drawn in one canvas instead of a view per sample.
struct GraphCard: View {
    let history: [Double]
    let metric: Theme.MetricType
    let formatter: (Double) -> String
    var height: CGFloat = 105
    var secondaryHistory: [Double]? = nil
    var secondaryColor: Color? = nil
    var fixedCeiling: Double? = nil
    var title: String = "Activity"
    var primaryLabel: String = "Current"
    var secondaryLabel: String = ""
    // Keep these after the legacy parameters: callers rely on synthesized initializer order.
    var timedHistory: MetricHistory? = nil
    var secondaryTimedHistory: MetricHistory? = nil

    @State private var sampleCount = 60
    @State private var frozen: [Double]?
    @State private var frozenSecondary: [Double]?
    @State private var hoverFraction: Double?

    private var accent: Color { Theme.accent(for: metric) }

    private var companion: Color {
        switch metric {
        case .cpu: return Theme.accentTeal
        case .memory: return Theme.pink
        case .network: return Theme.accentGreen
        case .disk: return Theme.accentYellow
        case .power: return Theme.accentYellow
        }
    }

    var body: some View {
        if let timedHistory {
            TimedGraphCard(
                history: timedHistory, secondaryHistory: secondaryTimedHistory,
                accent: accent, companion: companion, secondaryColor: secondaryColor, formatter: formatter,
                height: height, fixedCeiling: fixedCeiling, title: title,
                primaryLabel: primaryLabel, secondaryLabel: secondaryLabel,
                maximumContinuousGap: metric == .power ? 15 : 4.5)
        } else {
            legacyBody
        }
    }

    private var legacyBody: some View {
        let values = Array((frozen ?? history).suffix(sampleCount)).map { $0.isFinite ? max(0, $0) : 0 }
        let secondary = Array((frozen != nil ? frozenSecondary ?? [] : secondaryHistory ?? []).suffix(sampleCount))
            .map { $0.isFinite ? max(0, $0) : 0 }
        let ceiling = max(fixedCeiling ?? (max(values.max() ?? 0, secondary.max() ?? 0) * 1.15), 1)
        let index = selectedIndex(count: values.count)
        let current = index.map { values[$0] } ?? values.last ?? 0

        return GlassCard(padding: 14) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(title.uppercased())
                        .font(Theme.smallCaption).tracking(1)
                        .foregroundStyle(Theme.textSecondary)
                    Spacer()
                    HStack(spacing: 2) {
                        ForEach([20, 60], id: \.self) { count in
                            Button {
                                sampleCount = count
                                hoverFraction = nil
                            } label: {
                                Text("\(count)").font(Theme.smallCaption)
                                    .foregroundStyle(sampleCount == count ? Theme.textPrimary : Theme.textSecondary)
                                    .padding(.horizontal, 8).padding(.vertical, 4)
                                    .background(sampleCount == count ? accent.opacity(0.22) : .clear, in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .accessibleControlFocus(cornerRadius: 10)
                            .help("Show the latest \(count) samples")
                        }
                    }
                    .background(Theme.insetFill, in: Capsule())
                    Button {
                        if frozen == nil {
                            frozen = history
                            frozenSecondary = secondaryHistory
                        } else {
                            frozen = nil
                            frozenSecondary = nil
                        }
                        hoverFraction = nil
                    } label: {
                        Image(systemName: frozen == nil ? "pause.fill" : "play.fill")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(accent)
                            .frame(width: 26, height: 26)
                            .background(accent.opacity(0.14), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibleControlFocus(cornerRadius: 13)
                    .accessibilityLabel(frozen == nil ? "Freeze chart" : "Resume live chart")
                    .help(frozen == nil ? "Freeze this chart to inspect it" : "Resume live chart")
                }

                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Text(values.isEmpty ? "—" : formatter(current))
                        .font(Theme.rounded(26, weight: .bold))
                        .foregroundStyle(Theme.textPrimary)
                        .monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.7)
                    Text(index.map { "SAMPLE \($0 + 1)" } ?? (frozen == nil ? "LIVE" : "FROZEN"))
                        .font(Theme.smallCaption)
                        .foregroundStyle(accent)
                    Spacer(minLength: 0)
                }

                GeometryReader { geo in
                    Canvas { context, size in
                        let plot = CGRect(x: 4, y: 5, width: max(1, size.width - 8), height: max(1, size.height - 10))
                        for level in [0.0, 0.5, 1.0] {
                            let y = plot.maxY - plot.height * level
                            var grid = Path()
                            grid.move(to: CGPoint(x: plot.minX, y: y))
                            grid.addLine(to: CGPoint(x: plot.maxX, y: y))
                            context.stroke(grid, with: .color(Theme.gridLine), lineWidth: 0.5)
                        }
                        draw(values, color: accent, ceiling: ceiling, plot: plot, context: &context, filled: true)
                        if let color = secondaryColor {
                            draw(
                                secondary, color: color, ceiling: ceiling, plot: plot, context: &context, filled: false)
                        }
                        if let index {
                            let point = point(
                                index: index, value: values[index], count: values.count, ceiling: ceiling, plot: plot)
                            var rule = Path()
                            rule.move(to: CGPoint(x: point.x, y: plot.minY))
                            rule.addLine(to: CGPoint(x: point.x, y: plot.maxY))
                            context.stroke(
                                rule, with: .color(Theme.textSecondary), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                            context.fill(
                                Path(ellipseIn: CGRect(x: point.x - 4, y: point.y - 4, width: 8, height: 8)),
                                with: .color(Theme.textPrimary))
                        }
                    }
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let location): hoverFraction = min(1, max(0, location.x / max(geo.size.width, 1)))
                        case .ended: hoverFraction = nil
                        }
                    }
                    .overlay(alignment: .topLeading) {
                        Text(formatter(ceiling))
                            .font(Theme.smallCaption).foregroundStyle(Theme.textTertiary)
                            .padding(4).background(Theme.cardFill.opacity(0.9), in: Capsule())
                            .allowsHitTesting(false)
                    }
                    .overlay {
                        if values.isEmpty {
                            Text("Waiting for samples…")
                                .font(Theme.captionFont).foregroundStyle(Theme.textSecondary)
                        }
                    }
                }
                .frame(height: height)

                if !secondary.isEmpty, let color = secondaryColor {
                    HStack {
                        seriesLabel(primaryLabel, value: formatter(current), color: accent)
                        Spacer()
                        let secondaryIndex = index.map { max(0, secondary.count - values.count + $0) }
                        seriesLabel(
                            secondaryLabel,
                            value: formatter(
                                secondaryIndex.flatMap { secondary.indices.contains($0) ? secondary[$0] : nil }
                                    ?? secondary.last ?? 0), color: color)
                    }
                }
                HStack {
                    Text("\(values.count) samples")
                    Spacer()
                    Text("Avg \(formatter(values.isEmpty ? 0 : values.reduce(0, +) / Double(values.count)))")
                    Text("·")
                    Text("Peak \(formatter(values.max() ?? 0))")
                }
                .font(Theme.smallCaption).foregroundStyle(Theme.textSecondary).monospacedDigit()
            }
        }
    }

    private func selectedIndex(count: Int) -> Int? {
        guard let hoverFraction, count > 0 else { return nil }
        return min(count - 1, max(0, Int((hoverFraction * Double(sampleCount - 1)).rounded()) - (sampleCount - count)))
    }

    private func point(index: Int, value: Double, count: Int, ceiling: Double, plot: CGRect) -> CGPoint {
        CGPoint(
            x: plot.width * Double(sampleCount - count + index) / Double(sampleCount - 1),
            y: plot.maxY - plot.height * min(1, max(0, value / ceiling)))
    }

    private func draw(
        _ values: [Double], color: Color, ceiling: Double, plot: CGRect,
        context: inout GraphicsContext, filled: Bool
    ) {
        guard !values.isEmpty else { return }
        let points = values.enumerated().map {
            point(index: $0.offset, value: $0.element, count: values.count, ceiling: ceiling, plot: plot)
        }
        var line = Path()
        line.addLines(points)
        if filled, let first = points.first, let last = points.last {
            var area = line
            area.addLine(to: CGPoint(x: last.x, y: plot.maxY))
            area.addLine(to: CGPoint(x: first.x, y: plot.maxY))
            area.closeSubpath()
            context.fill(
                area,
                with: .linearGradient(
                    Gradient(colors: [color.opacity(0.16), color.opacity(0.01)]), startPoint: plot.origin,
                    endPoint: CGPoint(x: 0, y: plot.maxY)))
        }
        context.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: 2.3, lineCap: .round, lineJoin: .round))
        if let last = points.last {
            context.fill(
                Path(ellipseIn: CGRect(x: last.x - 3, y: last.y - 3, width: 6, height: 6)), with: .color(color))
        }
    }

    private func seriesLabel(_ title: String, value: String, color: Color) -> some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 5, height: 5)
            Text("\(title) \(value)").font(Theme.smallCaption).monospacedDigit()
                .foregroundStyle(Theme.textSecondary)
        }
    }
}

/// Timestamped mode is independent of legacy sample-count state and never mixes the two clocks.
private struct TimedGraphCard: View {
    let history: MetricHistory
    let secondaryHistory: MetricHistory?
    let accent: Color
    let companion: Color
    let secondaryColor: Color?
    let formatter: (Double) -> String
    let height: CGFloat
    let fixedCeiling: Double?
    let title: String
    let primaryLabel: String
    let secondaryLabel: String
    let maximumContinuousGap: TimeInterval

    @State private var range: HistoryRange = .fiveMinutes
    @State private var frozen: Snapshot?
    @State private var selectedTimestamp: Date?
    @State private var hoverAnchor: Date?
    @State private var timelineOrigin = Date()

    private struct Snapshot {
        let history: MetricHistory
        let secondary: MetricHistory?
        let anchor: Date
    }

    var body: some View {
        // Keep one structural view identity across freeze/resume so keyboard focus on the
        // plot is preserved, and anchor the periodic schedule to a stable origin.
        TimelineView(.periodic(from: timelineOrigin, by: 3)) { _ in
            let active =
                frozen
                ?? Snapshot(
                    history: history,
                    secondary: secondaryHistory,
                    anchor: hoverAnchor ?? Date())
            content(snapshot: active)
        }
    }

    private func content(snapshot: Snapshot) -> some View {
        let window = MetricHistoryWindow(history: snapshot.history, range: range, endingAt: snapshot.anchor)
        let secondary = snapshot.secondary?.points(in: range, endingAt: snapshot.anchor) ?? []
        let selection = selectedTimestamp.flatMap { date in window.points.first { $0.timestamp == date } }
        let current = selection ?? window.points.last
        let liveMode =
            current.map {
                snapshot.anchor.timeIntervalSince($0.timestamp) > maximumContinuousGap ? "LAST KNOWN" : "LIVE"
            } ?? "NO DATA"
        let displayMode = selection != nil ? "SELECTED" : (frozen != nil ? "FROZEN" : liveMode)
        let peak = max(window.points.map(\.value).max() ?? 0, secondary.map(\.value).max() ?? 0)
        let paddedPeak = peak < Double.greatestFiniteMagnitude / 1.15 ? peak * 1.15 : peak
        let ceiling = max(1, fixedCeiling.flatMap { $0.isFinite && $0 > 0 ? $0 : nil } ?? paddedPeak)
        let secondaryCurrent =
            selection.flatMap { selected in
                secondary.first { $0.timestamp == selected.timestamp }
            } ?? (selection == nil ? secondary.last : nil)

        return GlassCard(padding: 12) {
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Image(systemName: "waveform.path.ecg").foregroundStyle(companion)
                    Text(title.uppercased())
                        .font(Theme.console(11, weight: .bold)).tracking(0.5).foregroundStyle(accent)
                    Spacer(minLength: 4)
                    HStack(spacing: 2) {
                        ForEach(HistoryRange.allCases) { option in
                            Button {
                                range = option
                                selectedTimestamp = nil
                            } label: {
                                Text(option.label).font(Theme.smallCaption)
                                    .foregroundStyle(range == option ? companion : Theme.textSecondary)
                                    .padding(.horizontal, 7).padding(.vertical, 4)
                                    .background(range == option ? companion.opacity(0.14) : .clear, in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .accessibleControlFocus(cornerRadius: 10)
                            .help("Show the last \(option.label)")
                        }
                    }
                    .background(Theme.insetFill, in: Capsule())
                    Button {
                        frozen = frozen == nil ? snapshot : nil
                        selectedTimestamp = nil
                        hoverAnchor = nil
                    } label: {
                        Image(systemName: frozen == nil ? "pause.fill" : "play.fill")
                            .font(.system(size: 10, weight: .bold)).foregroundStyle(accent)
                            .frame(width: 26, height: 26)
                            .background(accent.opacity(0.14), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibleControlFocus(cornerRadius: 13)
                    .accessibilityLabel(frozen == nil ? "Freeze chart" : "Resume live chart")
                    .help(frozen == nil ? "Freeze this chart, not telemetry" : "Resume live chart")
                }

                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Text(current.map { formatter($0.value) } ?? "—")
                        .font(Theme.console(21, weight: .bold)).foregroundStyle(Theme.textPrimary)
                        .lineLimit(1).minimumScaleFactor(0.7)
                    Text(displayMode)
                        .font(Theme.console(10, weight: .semibold))
                        .foregroundStyle(frozen == nil ? companion : Theme.accentOrange)
                    Spacer(minLength: 0)
                    if let current {
                        Text(current.timestamp, format: .dateTime.month().day().hour().minute().second())
                            .font(Theme.smallCaption).foregroundStyle(Theme.textSecondary).monospacedDigit()
                    }
                }

                TimedMetricPlot(
                    window: window, secondary: secondary, accent: accent, companion: companion,
                    secondaryColor: secondaryColor,
                    ceiling: ceiling, selection: selection, formatter: formatter,
                    maximumContinuousGap: maximumContinuousGap,
                    onHover: { sample in
                        if let sample {
                            if hoverAnchor == nil && frozen == nil { hoverAnchor = snapshot.anchor }
                            selectedTimestamp = sample.timestamp
                        } else {
                            hoverAnchor = nil
                            selectedTimestamp = nil
                        }
                    }
                )
                .frame(height: height - 16)
                .focusable()
                .accessibleControlFocus(cornerRadius: 6)
                .accessibilityLabel("\(title) chart")
                .accessibilityValue(current.map { formatter($0.value) } ?? "No data")
                .accessibilityHint("Use left and right arrow keys to inspect samples, Escape to clear selection")
                .onKeyPress(keys: [.leftArrow], phases: .down) { press in
                    guard
                        PanelKeyboardPolicy.allowsNamedKey(
                            modifiers: press.modifiers, isEditingText: false)
                    else { return .ignored }
                    adjust(.decrement, points: window.points)
                    return .handled
                }
                .onKeyPress(keys: [.rightArrow], phases: .down) { press in
                    guard
                        PanelKeyboardPolicy.allowsNamedKey(
                            modifiers: press.modifiers, isEditingText: false)
                    else { return .ignored }
                    adjust(.increment, points: window.points)
                    return .handled
                }
                .onKeyPress(keys: [.escape], phases: .down) { press in
                    guard selectedTimestamp != nil,
                        PanelKeyboardPolicy.allowsNamedKey(
                            modifiers: press.modifiers, isEditingText: false)
                    else { return .ignored }
                    selectedTimestamp = nil
                    hoverAnchor = nil
                    return .handled
                }

                HStack {
                    Text(window.startingAt, format: .dateTime.hour().minute())
                    Spacer()
                    Text(window.endingAt, format: .dateTime.hour().minute())
                }
                .font(Theme.smallCaption).foregroundStyle(Theme.textTertiary).monospacedDigit()

                if secondaryColor != nil {
                    HStack {
                        HStack(spacing: 5) {
                            Circle().fill(accent).frame(width: 5, height: 5)
                            Text("\(primaryLabel) \(current.map { formatter($0.value) } ?? "—")")
                        }
                        Spacer()
                        HStack(spacing: 5) {
                            Circle().fill(secondaryColor ?? accent).frame(width: 5, height: 5)
                            Text("\(secondaryLabel) \(secondaryCurrent.map { formatter($0.value) } ?? "—")")
                        }
                    }
                    .font(Theme.smallCaption).foregroundStyle(Theme.textSecondary).monospacedDigit()
                }
                HStack {
                    Text("\(window.points.count) \(range == .fiveMinutes ? "samples" : "means")")
                    Spacer(minLength: 4)
                    Text("\(range == .fiveMinutes ? "Avg" : "Avg mean") \(mean(window.points).map(formatter) ?? "—")")
                    Text("·")
                    Text(
                        "\(range == .fiveMinutes ? "Peak" : "Peak mean") \(window.points.map(\.value).max().map(formatter) ?? "—")"
                    )
                }
                .font(Theme.smallCaption).foregroundStyle(Theme.textSecondary).monospacedDigit()
                Text(
                    range == .fiveMinutes
                        ? "Gaps over \(String(format: "%g", maximumContinuousGap))s are unconnected"
                        : "\(Int(range.bucketDuration))s sample means · points unconnected"
                )
                .font(Theme.smallCaption).foregroundStyle(Theme.textTertiary)
            }
        }
    }

    private func mean(_ points: [TimedMetricSample]) -> Double? {
        guard !points.isEmpty else { return nil }
        return points.enumerated().reduce(0) { result, item in
            result + (item.element.value - result) / Double(item.offset + 1)
        }
    }

    private func adjust(_ direction: HistoryInspectionDirection, points: [TimedMetricSample]) {
        guard !points.isEmpty else { return }
        let index = selectedTimestamp.flatMap { date in points.firstIndex { $0.timestamp == date } } ?? points.count - 1
        switch direction {
        case .increment: selectedTimestamp = points[min(points.count - 1, index + 1)].timestamp
        case .decrement: selectedTimestamp = points[max(0, index - 1)].timestamp
        }
    }
}

/// Coarse aggregates are discrete dots, not connected lines: even within-bucket gaps must not
/// masquerade as continuous measurements. Raw lines only connect normal app polling intervals.
private struct TimedMetricPlot: View {
    let window: MetricHistoryWindow
    let secondary: [TimedMetricSample]
    let accent: Color
    let companion: Color
    let secondaryColor: Color?
    let ceiling: Double
    let selection: TimedMetricSample?
    let formatter: (Double) -> String
    let maximumContinuousGap: TimeInterval
    let onHover: (TimedMetricSample?) -> Void

    var body: some View {
        GeometryReader { geometry in
            Canvas { context, size in
                let plot = CGRect(x: 0, y: 5, width: size.width, height: max(1, size.height - 10))
                var ticks = Path()
                for column in 0...20 {
                    let x = plot.width * CGFloat(column) / 20
                    ticks.move(to: CGPoint(x: x, y: plot.minY))
                    ticks.addLine(to: CGPoint(x: x, y: plot.maxY))
                }
                context.stroke(ticks, with: .color(Theme.gridLine), style: StrokeStyle(lineWidth: 1, dash: [1, 4]))
                for level in [0.0, 0.25, 0.5, 0.75, 1.0] {
                    let y = plot.maxY - plot.height * level
                    var grid = Path()
                    grid.move(to: CGPoint(x: plot.minX, y: y))
                    grid.addLine(to: CGPoint(x: plot.maxX, y: y))
                    context.stroke(grid, with: .color(Theme.gridLine), lineWidth: 0.5)
                }
                draw(window.points, color: accent, highlight: companion, plot: plot, context: &context)
                if let secondaryColor {
                    draw(secondary, color: secondaryColor, highlight: secondaryColor, plot: plot, context: &context)
                }
                if let selection {
                    let location = point(selection, plot: plot)
                    var rule = Path()
                    rule.move(to: CGPoint(x: location.x, y: plot.minY))
                    rule.addLine(to: CGPoint(x: location.x, y: plot.maxY))
                    context.stroke(
                        rule, with: .color(Theme.textSecondary), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    context.fill(
                        Path(ellipseIn: CGRect(x: location.x - 4, y: location.y - 4, width: 8, height: 8)),
                        with: .color(Theme.textPrimary))
                }
            }
            .background(Theme.insetFill, in: RoundedRectangle(cornerRadius: 4))
            .onContinuousHover { phase in
                switch phase {
                case .active(let location):
                    onHover(window.nearestSample(to: location.x / max(1, geometry.size.width)))
                case .ended: onHover(nil)
                }
            }
            .overlay(alignment: .topLeading) {
                Text(formatter(ceiling)).font(Theme.smallCaption).foregroundStyle(Theme.textTertiary)
                    .padding(4).background(Theme.cardFill.opacity(0.9), in: Capsule())
                    .allowsHitTesting(false)
            }
            .overlay {
                if window.points.isEmpty {
                    Text("No samples in this window")
                        .font(Theme.captionFont).foregroundStyle(Theme.textSecondary)
                }
            }
        }
    }

    private func point(_ sample: TimedMetricSample, plot: CGRect) -> CGPoint {
        CGPoint(
            x: plot.minX + plot.width * window.fraction(at: sample.timestamp),
            y: plot.maxY - plot.height * min(1, max(0, sample.value / ceiling)))
    }

    private func draw(
        _ samples: [TimedMetricSample], color: Color, highlight: Color, plot: CGRect, context: inout GraphicsContext
    ) {
        var line = Path()
        var area = Path()
        var dots = Path()
        var previous: TimedMetricSample?
        for sample in samples {
            let location = point(sample, plot: plot)
            if window.range == .fiveMinutes, let previous,
                sample.timestamp.timeIntervalSince(previous.timestamp) <= maximumContinuousGap
            {
                line.addLine(to: location)
                // Only shade measured intervals. Missing time and bucketed samples stay blank.
                let start = point(previous, plot: plot)
                area.move(to: start)
                area.addLine(to: location)
                area.addLine(to: CGPoint(x: location.x, y: plot.maxY))
                area.addLine(to: CGPoint(x: start.x, y: plot.maxY))
                area.closeSubpath()
            } else {
                line.move(to: location)
            }
            dots.addEllipse(in: CGRect(x: location.x - 1.5, y: location.y - 1.5, width: 3, height: 3))
            previous = sample
        }
        let top = CGPoint(x: 0, y: plot.minY)
        let bottom = CGPoint(x: 0, y: plot.maxY)
        context.fill(
            area,
            with: .linearGradient(
                Gradient(colors: [highlight.opacity(0.52), color.opacity(0.32), color.opacity(0.04)]),
                startPoint: top, endPoint: bottom))
        context.stroke(line, with: .color(color.opacity(0.16)), lineWidth: 5)
        context.stroke(
            line, with: .linearGradient(Gradient(colors: [highlight, color]), startPoint: top, endPoint: bottom),
            style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
        if let last = samples.last, window.range == .fiveMinutes {
            let tip = point(last, plot: plot)
            context.fill(
                Path(ellipseIn: CGRect(x: tip.x - 5, y: tip.y - 5, width: 10, height: 10)),
                with: .color(color.opacity(0.28)))
            context.fill(
                Path(ellipseIn: CGRect(x: tip.x - 2.5, y: tip.y - 2.5, width: 5, height: 5)),
                with: .color(highlight))
        }
        context.fill(
            dots, with: .linearGradient(Gradient(colors: [highlight, color]), startPoint: top, endPoint: bottom))
    }
}

private enum HistoryInspectionDirection { case increment, decrement }
