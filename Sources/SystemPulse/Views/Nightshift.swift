import SwiftUI

/// Give the compositor small sprites to move. No display link, timer, or
/// frame-by-frame layout on the monitor's own CPU.
struct MotionOverlay: NSViewRepresentable {
    enum Scene: Equatable {
        case city
        case district(MetricTab)
        case streams(Int, Int, Color, Color)
    }
    let scene: Scene
    var tempo: Float = 1
    @Environment(\.colorScheme) private var scheme

    func makeNSView(context: Context) -> SpriteView {
        let view = SpriteView()
        view.wantsLayer = true
        return view
    }

    func updateNSView(_ view: SpriteView, context: Context) {
        view.configure(scene, scheme: scheme)
        // Change cadence without jumping the animation back to its first frame.
        if let layer = view.layer, layer.speed != tempo {
            let now = layer.superlayer?.convertTime(CACurrentMediaTime(), from: nil) ?? CACurrentMediaTime()
            layer.timeOffset += (now - layer.beginTime) * (Double(layer.speed) - Double(tempo))
            layer.speed = tempo
        }
    }

    final class SpriteView: NSView {
        private var scene: Scene?
        private var scheme: ColorScheme?
        private var renderedSize = CGSize.zero
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        func configure(_ scene: Scene, scheme: ColorScheme) {
            guard self.scene != scene || self.scheme != scheme else { return }
            self.scene = scene
            self.scheme = scheme
            renderedSize = .zero
            needsLayout = true
        }

        override func layout() {
            super.layout()
            guard let layer, let scene, !bounds.isEmpty, bounds.size != renderedSize else { return }
            renderedSize = bounds.size
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            defer { CATransaction.commit() }
            layer.sublayers = nil
            let root = CALayer()
            root.anchorPoint = .zero
            root.masksToBounds = true
            layer.addSublayer(root)
            switch scene {
            case .district(let tab):
                root.bounds.size = CGSize(width: 820, height: 271)
                root.setAffineTransform(CGAffineTransform(scaleX: bounds.width / 820, y: bounds.height / 271))
                district(tab, root: root)
            case .city:
                root.bounds.size = CGSize(width: 1792, height: 592)
                root.setAffineTransform(CGAffineTransform(scaleX: bounds.width / 1792, y: bounds.height / 592))
                city(root)
            case .streams(let first, let second, let a, let b):
                root.bounds = bounds
                for (index, count) in [first, second].enumerated() {
                    let y = bounds.height * (index == 0 ? 0.25 : 0.75)
                    let color = NSColor(index == 0 ? a : b)
                    for n in 0..<count {
                        let light = block(root, CGRect(x: -7, y: y - 2, width: 7, height: 4), color)
                        let distance = bounds.width + 7
                        let phase = (Double(n) * 0.618 + 0.25).truncatingRemainder(dividingBy: 1)
                        move(
                            light, from: index == 0 ? distance : 0, to: index == 0 ? 0 : distance,
                            axis: "x", duration: 2.5, phase: phase)
                    }
                }
            }
        }

        @discardableResult func block(_ parent: CALayer, _ frame: CGRect, _ color: NSColor) -> CALayer {
            let sprite = CALayer()
            sprite.frame = frame
            sprite.backgroundColor = color.cgColor
            parent.addSublayer(sprite)
            return sprite
        }

        func move(
            _ sprite: CALayer, from: CGFloat, to: CGFloat, axis: String, duration: Double, phase: Double = 0
        ) {
            let animation = CABasicAnimation(keyPath: "transform.translation." + axis)
            animation.fromValue = from
            animation.toValue = to
            animation.duration = duration
            animation.repeatCount = .infinity
            animation.timeOffset = phase * duration
            sprite.add(animation, forKey: axis)
        }

        private func city(_ root: CALayer) {
            // Two staggered curtains, each repeating exactly one window height.
            for plane in 0..<2 {
                let drops = CGMutablePath()
                for i in stride(from: plane, to: 68, by: 2) {
                    let x = 657 + i * 239 % 613
                    for offset in [-592, 0] {
                        let y = i * 113 % 592 + offset
                        drops.move(to: CGPoint(x: x, y: y))
                        drops.addLine(to: CGPoint(x: x - 3, y: y + 12 + i % 17))
                    }
                }
                let sheet = CAShapeLayer()
                sheet.path = drops
                sheet.fillColor = nil
                sheet.strokeColor = NSColor.cyan.withAlphaComponent(0.42).cgColor
                sheet.lineWidth = 3
                root.addSublayer(sheet)
                move(sheet, from: 0, to: 592, axis: "y", duration: plane == 0 ? 1.4 : 2.1)
            }

            let mint = NSColor(srgbRed: 0.32, green: 1, blue: 0.81, alpha: 1)
            let sky = block(root, CGRect(x: 685, y: 52, width: 594, height: 134), .clear)
            sky.masksToBounds = true
            let tram = block(sky, CGRect(x: 0, y: 0, width: 91, height: 18), .black)
            block(tram, CGRect(x: -45, y: 9, width: 46, height: 4), .systemPink)
            block(tram, CGRect(x: 7, y: -3, width: 74, height: 5), mint)
            block(tram, CGRect(x: 6, y: 13, width: 81, height: 5), .systemPink)
            for i in 0..<7 { block(tram, CGRect(x: 6 + i * 11, y: 4, width: 7, height: 6), mint) }
            block(tram, CGRect(x: 85, y: 7, width: 10, height: 6), .white)
            move(tram, from: -110, to: 900, axis: "x", duration: 8, phase: 0.32)
            move(tram, from: 107, to: -22, axis: "y", duration: 8, phase: 0.32)

            let eyelids = CALayer()
            root.addSublayer(eyelids)
            for x in [1430, 1481] {
                let fur = NSColor(srgbRed: 0.10, green: 0.11, blue: 0.22, alpha: 1)
                block(eyelids, CGRect(x: x - 17, y: 236, width: 34, height: 34), fur).cornerRadius = 17
                block(eyelids, CGRect(x: x - 11, y: 253, width: 22, height: 4), mint)
            }
            let blink = CAKeyframeAnimation(keyPath: "opacity")
            blink.values = [0, 0, 1, 1, 0, 0]
            blink.keyTimes = [0, 0.53, 0.54, 0.57, 0.58, 1]
            blink.duration = 5.7
            blink.repeatCount = .infinity
            eyelids.add(blink, forKey: "blink")
        }
    }
}

struct MotionGate: View {
    let store: MonitorStore
    let scene: MotionOverlay.Scene
    var tempo: Float = 1
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        if enabled && !reduceMotion && store.isPanelVisible && store.pollingState == .running {
            MotionOverlay(scene: scene, tempo: tempo).allowsHitTesting(false).accessibilityHidden(true)
        } else if case .streams(let first, let second, let a, let b) = scene {
            Canvas { context, size in
                for (i, count) in [first, second].enumerated() {
                    for n in 0..<count {
                        let x = size.width * CGFloat(n + 1) / CGFloat(count + 1)
                        let y = size.height * (i == 0 ? 0.25 : 0.75)
                        context.fill(
                            Path(CGRect(x: x - 3.5, y: y - 2, width: 7, height: 4)), with: .color(i == 0 ? a : b))
                    }
                }
            }
        }
    }
}

struct Nightshift: View {
    let store: MonitorStore
    let showCPU: Bool
    let thermal: String
    static let art = Bundle.module.url(forResource: "Nightshift", withExtension: "jpg", subdirectory: "Art")
        .flatMap(NSImage.init(contentsOf:))
    private let mint = Color(red: 0.32, green: 1, blue: 0.81)

    var body: some View {
        let history = showCPU && store.hasCPUReading ? Array(store.cpuHistory.suffix(24)) : []
        ZStack(alignment: .leading) {
            if let art = Self.art {
                Image(nsImage: art).resizable().accessibilityHidden(true)
                Canvas { context, size in
                    context.scaleBy(x: size.width / 1792, y: size.height / 592)
                    monitor(&context, samples: history)
                }
                MotionGate(store: store, scene: .city)
            }
            LinearGradient(
                stops: [
                    .init(color: .black.opacity(0.52), location: 0),
                    .init(color: .black.opacity(0.37), location: 0.29),
                    .init(color: .clear, location: 0.43),
                ],
                startPoint: .leading, endPoint: .trailing)
            VStack(alignment: .leading, spacing: 7) {
                Text("> UPTIME").tracking(1.2).foregroundStyle(mint)
                Text(store.systemInfo.uptime > 0 ? ByteFormatter.formatUptime(store.systemInfo.uptime) : "—")
                    .font(Theme.console(17, weight: .bold))
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .padding(.bottom, 5)
                Label(
                    store.systemInfo.processCount > 0 ? "\(store.systemInfo.processCount) procs" : "— procs",
                    systemImage: "square.stack.3d.up")
                Label(thermal, systemImage: "thermometer.medium")
                    .foregroundStyle(thermalTint)
                    .accessibilityLabel("Thermal state: \(thermal)")
            }
            .font(Theme.console(11, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 129, alignment: .leading)
            .padding(.leading, 14)
        }
        .frame(height: 143)
        .background(Color.black)
        .clipShape(RoundedRectangle(cornerRadius: Theme.cardCorner))
        .overlay(RoundedRectangle(cornerRadius: Theme.cardCorner).strokeBorder(Theme.cardStroke))
    }

    private var thermalTint: Color {
        switch store.systemInfo.thermalState {
        case .fair: return .yellow
        case .serious, .critical: return Color(red: 1, green: 0.5, blue: 0.56)
        default: return mint
        }
    }

    private func monitor(_ context: inout GraphicsContext, samples: [Double]) {
        let screen = CGRect(x: 1577, y: 286, width: 120, height: 68)
        context.fill(Path(screen), with: .color(Color(red: 0, green: 0.19, blue: 0.23)))
        guard !samples.isEmpty else { return }
        var trace = Path()
        for (index, load) in samples.enumerated() {
            let x = screen.maxX - 4 - CGFloat(samples.count - 1 - index) * 4.8
            let point = CGPoint(x: x, y: 347 - min(100, max(0, load)) * 0.55)
            if index == 0 { trace.move(to: point) } else { trace.addLine(to: point) }
        }
        context.stroke(trace, with: .color(mint.opacity(0.27)), lineWidth: 11)
        context.stroke(trace, with: .color(mint), lineWidth: 5)
    }
}

/// One column per core, with a continuous fill underneath an LED mask.
struct CoreLights: View {
    let cores: [Double]
    var spectrum = false

    var body: some View {
        Canvas { context, size in
            let step = size.width / CGFloat(max(1, cores.count))
            let height = size.height / 7
            for (index, usage) in cores.enumerated() {
                for row in 0..<7 {
                    let color: Color
                    if spectrum {
                        color = row >= 5 ? Theme.accentOrange : row >= 2 ? Theme.accentBlue : Theme.accentTeal
                    } else {
                        color = usage > 80 ? Theme.accentOrange : Theme.accentBlue
                    }
                    let rect = CGRect(
                        x: step * CGFloat(index), y: size.height - CGFloat(row + 1) * height,
                        width: step * 0.88, height: height - 1)
                    context.fill(Path(rect), with: .color(Theme.trackColor))
                    let level = min(1, max(0, usage * 0.07 - Double(row)))
                    if level > 0 {
                        let fill = rect.divided(atDistance: rect.height * level, from: .maxYEdge).slice
                        context.fill(Path(fill), with: .color(color))
                    }
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// Address-order fill, not a claim about physical memory layout.
struct CellBank: View {
    let fraction: Double
    let color: Color
    var rows = 1
    var columns = 28

    var body: some View {
        Canvas { context, size in
            let w = size.width / CGFloat(columns)
            let h = size.height / CGFloat(rows)
            var cells = Path()
            var filled = Path()
            for i in 0..<(rows * columns) {
                let rect = CGRect(
                    x: w * CGFloat(i % columns), y: h * CGFloat(i / columns),
                    width: w - 1.5, height: h - 1.5)
                cells.addRect(rect)
                let fill = min(1, max(0, fraction * Double(rows * columns) - Double(i)))
                if fill > 0 {
                    filled.addRect(
                        CGRect(origin: rect.origin, size: CGSize(width: rect.width * fill, height: rect.height)))
                }
            }
            context.fill(cells, with: .color(Theme.trackColor))
            context.fill(filled, with: .color(color))
        }
        .accessibilityHidden(true)
    }
}

/// Each extra order of magnitude adds a light. No packets for zero traffic.
/// Fixed velocity avoids discontinuities whenever the sampled rate changes.
struct TrafficLanes: View {
    let store: MonitorStore
    let incoming: Double
    let outgoing: Double
    var incomingTint = Theme.accentTeal
    var outgoingTint = Theme.accentBlue

    nonisolated static func lights(_ rate: Double) -> Int {
        guard rate.isFinite, rate > 0 else { return 0 }
        return min(10, 1 + Int(log10(max(1, rate))))
    }

    var body: some View {
        ZStack {
            Canvas { context, size in
                for y in [size.height * 0.25, size.height * 0.75] {
                    context.fill(
                        Path(CGRect(x: 0, y: y - 1, width: size.width, height: 2)), with: .color(Theme.trackColor))
                }
            }
            MotionGate(
                store: store, scene: .streams(Self.lights(incoming), Self.lights(outgoing), incomingTint, outgoingTint))
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
