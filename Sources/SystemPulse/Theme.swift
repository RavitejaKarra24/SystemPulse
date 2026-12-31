import SwiftUI

/// Nightshift: phosphor on ink in the dark, printer inks on cool paper in daylight.
enum Theme {
    private static func ink(_ night: Int, _ day: Int) -> Color {
        Color(
            nsColor: NSColor(name: nil) { appearance in
                let rgb = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? night : day
                return NSColor(
                    srgbRed: CGFloat(rgb >> 16) / 255,
                    green: CGFloat(rgb >> 8 & 255) / 255,
                    blue: CGFloat(rgb & 255) / 255, alpha: 1)
            })
    }

    static let background = ink(0x080E19, 0xEAF1F7)
    static let cardFill = ink(0x101B2B, 0xFBFDFF)
    static let cardFillRaised = ink(0x192B40, 0xFFFFFF)
    static let cardStroke = ink(0x273B50, 0xBFCDDA)
    static let insetFill = ink(0x0A1421, 0xE1EBF3)
    static let insetStroke = cardStroke
    static let rowHover = accentTeal.opacity(0.10)

    static let accentBlue = ink(0x66C7FF, 0x005DA1)
    static let accentViolet = ink(0xC8A5FF, 0x7032AE)
    static let pink = ink(0xFF92CD, 0xA7246B)
    static let accentTeal = ink(0x39F7CA, 0x006952)
    static let accentOrange = ink(0xFFB36F, 0x9A4705)
    static let accentGreen = ink(0xA4F57E, 0x276719)
    static let accentRed = ink(0xFF829B, 0xAB1545)
    static let accentYellow = ink(0xFFE378, 0x815600)

    static let textPrimary = ink(0xEDFAFF, 0x0B1D31)
    static let textSecondary = ink(0xB3C9DD, 0x364F65)
    static let textTertiary = ink(0x92AFC7, 0x496175)
    static let gridLine = textSecondary.opacity(0.18)
    static let trackColor = ink(0x24374C, 0xDAE6F0)
    static let dividerColor = cardStroke

    // MARK: - Metric coloring

    enum MetricType {
        case cpu, memory, network, disk, power
    }

    static func accent(for metric: MetricType) -> Color {
        switch metric {
        case .cpu: return accentBlue
        case .memory: return accentViolet
        case .network: return accentTeal
        case .disk: return accentOrange
        case .power: return accentGreen
        }
    }

    static func pillGradient(for metric: MetricType) -> LinearGradient {
        let c = accent(for: metric)
        return LinearGradient(
            colors: [c, c.opacity(0.82)],
            startPoint: .topLeading, endPoint: .bottomTrailing
        )
    }

    static func loadColor(_ percent: Double) -> Color {
        switch LoadColor.forPercent(percent) {
        case .critical: return accentRed
        case .warning: return accentOrange
        case .normal: return accentGreen
        }
    }

    static func pressureColor(_ pressure: MemoryPressure) -> Color {
        switch pressure {
        case .normal: return accentGreen
        case .warning: return accentOrange
        case .critical: return accentRed
        }
    }

    // MARK: - Layout

    static let popoverWidth: CGFloat = 460
    static let cardCorner: CGFloat = 11
    static let pillCorner: CGFloat = 10
    static let outerPadding: CGFloat = 14
    static let sectionGap: CGFloat = 10

    // MARK: - Typography

    static func rounded(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .default)
    }

    static func console(_ size: CGFloat, weight: Font.Weight = .medium) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }

    static let titleFont = console(17, weight: .bold)
    static let tabFont = rounded(10.5, weight: .medium)
    static let bigValueFont = console(27, weight: .bold)
    static let heroFont = rounded(22, weight: .bold)
    static let valueFont = console(15, weight: .semibold)
    static let rowNameFont = rounded(13, weight: .medium)
    static let rowValueFont = rounded(13, weight: .semibold)
    static let captionFont = rounded(11, weight: .regular)
    static let smallCaption = rounded(11, weight: .medium)
    static let badgeFont = rounded(10, weight: .semibold)
    static let buttonFont = rounded(13, weight: .semibold)

    // MARK: - Animation

    static let pageAnimation = Animation.easeInOut(duration: 0.20)
    static let smoothSpring = Animation.spring(response: 0.4, dampingFraction: 0.85)
    static let quickSpring = Animation.spring(response: 0.28, dampingFraction: 0.8)
    static let snappy = Animation.spring(response: 0.22, dampingFraction: 0.86)
}

// MARK: - Reusable background

struct AppBackground: View {
    var body: some View {
        Theme.background
    }
}

// MARK: - Card container

struct GlassCard<Content: View>: View {
    let content: Content
    var padding: CGFloat = 16
    var elevated: Bool = false

    init(padding: CGFloat = 16, elevated: Bool = false, @ViewBuilder content: () -> Content) {
        self.padding = padding
        self.elevated = elevated
        self.content = content()
    }

    var body: some View {
        content
            .padding(padding)
            .background(
                ZStack {
                    RoundedRectangle(cornerRadius: Theme.cardCorner, style: .continuous)
                        .fill(elevated ? Theme.cardFillRaised : Theme.cardFill)

                    RoundedRectangle(cornerRadius: Theme.cardCorner, style: .continuous)
                        .strokeBorder(Theme.cardStroke, lineWidth: 1)
                }
            )
    }
}

// MARK: - Pill buttons

struct FilledPillButton: View {
    let title: String
    let color: Color
    var isDestructive: Bool = false
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    private var activeHover: Bool { isEnabled && isHovered }

    var body: some View {
        Button(role: isDestructive ? .destructive : nil, action: action) {
            Text(title)
                .font(Theme.buttonFont)
                .foregroundStyle(isEnabled ? color : Theme.textSecondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(
                    (isEnabled ? color : Theme.textSecondary).opacity(activeHover ? 0.18 : (isEnabled ? 0.10 : 0.06)),
                    in: RoundedRectangle(cornerRadius: Theme.pillCorner, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.pillCorner, style: .continuous).strokeBorder(
                        (isEnabled ? color : Theme.cardStroke).opacity(isEnabled ? 0.24 : 0.6), lineWidth: 1)
                )
                .contentShape(RoundedRectangle(cornerRadius: Theme.pillCorner, style: .continuous))
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : 0.55)
        .accessibleControlFocus(cornerRadius: Theme.pillCorner)
        .onHover { isHovered = isEnabled && $0 }
        .animation(Theme.snappy, value: activeHover)
    }
}

struct OutlinePillButton: View {
    let title: String
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    private var activeHover: Bool { isEnabled && isHovered }

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(Theme.buttonFont)
                .foregroundStyle(isEnabled ? Theme.textPrimary : Theme.textSecondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(
                    ZStack {
                        RoundedRectangle(cornerRadius: Theme.pillCorner, style: .continuous).fill(
                            activeHover ? Theme.rowHover : Theme.insetFill)
                        RoundedRectangle(cornerRadius: Theme.pillCorner, style: .continuous).strokeBorder(
                            Theme.cardStroke, lineWidth: 1)
                    }
                )
                .contentShape(RoundedRectangle(cornerRadius: Theme.pillCorner, style: .continuous))
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : 0.55)
        .accessibleControlFocus(cornerRadius: Theme.pillCorner)
        .onHover { isHovered = isEnabled && $0 }
        .animation(Theme.snappy, value: activeHover)
    }
}

// MARK: - Usage micro-bar

struct UsageBar: View {
    let value: Double
    let maxValue: Double
    let color: Color
    var width: CGFloat = 44

    private var fraction: CGFloat {
        guard maxValue > 0, value.isFinite, maxValue.isFinite else { return 0 }
        return CGFloat(min(1, max(0, value / maxValue)))
    }

    var body: some View {
        ZStack(alignment: .leading) {
            Capsule().fill(Theme.trackColor)
            Capsule()
                .fill(
                    LinearGradient(
                        colors: [color.opacity(0.7), color],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
                .frame(width: width * fraction)
        }
        .frame(width: width, height: 4)
        .animation(Theme.quickSpring, value: fraction)
    }
}

// MARK: - Section label

struct SectionLabel: View {
    let text: String
    var trailing: String? = nil

    var body: some View {
        HStack {
            Text(text.uppercased())
                .font(Theme.console(11, weight: .semibold))
                .tracking(0.8)
                .foregroundStyle(Theme.textTertiary)
            Spacer()
            if let trailing {
                Text(trailing)
                    .font(Theme.smallCaption)
                    .foregroundStyle(Theme.textTertiary)
                    .monospacedDigit()
            }
        }
    }
}

// MARK: - Toast banner

struct ToastBanner: View {
    let toast: ToastMessage
    var onDismiss: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: toast.isError ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                    .foregroundStyle(toast.isError ? Theme.accentRed : Theme.accentGreen)
                Text(toast.isError ? "Action failed" : "Status")
                    .font(Theme.rowNameFont).foregroundStyle(Theme.textPrimary)
                Spacer(minLength: 4)
                if let onDismiss {
                    Button("Dismiss", action: onDismiss)
                        .controlSize(.small)
                }
            }
            if toast.isError {
                ViewThatFits(in: .vertical) {
                    messageText
                    ScrollView { messageText }.frame(height: 110)
                }
            } else {
                messageText
            }
        }
        .padding(14)
        .frame(maxWidth: Theme.popoverWidth - 40, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.regularMaterial)
        }
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(
                Theme.cardStroke, lineWidth: 1)
        )
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    private var messageText: some View {
        Text(toast.text)
            .font(Theme.captionFont).foregroundStyle(Theme.textPrimary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .textSelection(.enabled)
    }
}

// MARK: - Inset surface helper

struct InsetSurface: ViewModifier {
    var cornerRadius: CGFloat = 12

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(Theme.insetFill)
                    .overlay(
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .strokeBorder(
                                Theme.insetStroke, lineWidth: 1)
                    )
            )
    }
}

/// Observe the native button's focus without an extra focus stop or key handler.
struct AccessibleControlFocus: ViewModifier {
    var cornerRadius: CGFloat = 8
    @FocusState private var focused: Bool
    @Environment(\.isEnabled) private var isEnabled

    func body(content: Content) -> some View {
        content.focused($focused)
            .overlay {
                ControlFocusOutline(isFocused: focused && isEnabled, cornerRadius: cornerRadius)
                    .allowsHitTesting(false)
            }
    }
}

struct ControlFocusOutline: View {
    let isFocused: Bool
    var cornerRadius: CGFloat = 8
    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius)
            .strokeBorder(Color(nsColor: .keyboardFocusIndicatorColor), lineWidth: 2)
            .opacity(isFocused ? 1 : 0)
    }
}

extension View {
    func accessibleControlFocus(cornerRadius: CGFloat = 8) -> some View {
        modifier(AccessibleControlFocus(cornerRadius: cornerRadius))
    }

    func insetSurface(cornerRadius: CGFloat = 12) -> some View {
        modifier(InsetSurface(cornerRadius: cornerRadius))
    }
}
