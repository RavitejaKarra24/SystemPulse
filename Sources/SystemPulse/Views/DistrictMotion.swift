import SwiftUI

/// Sprite positions use the same 820 × 271 artboard for every district.
/// Only the parent time scale changes as the store publishes measurements.
extension MotionOverlay.SpriteView {
    func district(_ tab: MetricTab, root: CALayer) {
        switch tab {
        case .overview: break
        case .cpu:
            // A pressure wave runs out to the edges of the floating die.
            let pulse = CAShapeLayer()
            pulse.position = CGPoint(x: 558, y: 101)
            let diamond = CGMutablePath()
            diamond.addLines(between: [
                CGPoint(x: -55, y: 0), CGPoint(x: 0, y: -34),
                CGPoint(x: 55, y: 0), CGPoint(x: 0, y: 34),
            ])
            diamond.closeSubpath()
            pulse.path = diamond
            pulse.strokeColor = NSColor.white.cgColor
            pulse.fillColor = NSColor.cyan.withAlphaComponent(0.35).cgColor
            pulse.lineWidth = 4
            root.addSublayer(pulse)
            expand(pulse, from: 0.27, to: 1.15, duration: 2.1)
            for n in 0..<19 {
                let x = 498 + n * 47 % 121
                let spark = block(
                    root, CGRect(x: x, y: 171, width: 3, height: 4 + n % 3),
                    n.isMultiple(of: 3) ? .systemOrange : .yellow)
                let drift = CGFloat(x - 557) * 1.85
                driftUp(spark, index: n, dx: drift, dy: -CGFloat(74 + n * 17 % 101), duration: 1.8)
            }
        case .memory:
            // A small school swims through the gap between the cables and tentacles.
            for n in 0..<4 {
                let fish = CALayer()
                fish.position = CGPoint(x: 578, y: 144 + n * 13)
                let color = n.isMultiple(of: 2) ? NSColor.cyan : NSColor.systemPink
                block(fish, CGRect(x: -6, y: -2, width: 11, height: 5), color)
                block(fish, CGRect(x: 5, y: -4, width: 3, height: 9), color)
                block(fish, CGRect(x: -4, y: -1, width: 2, height: 2), .black)
                root.addSublayer(fish)
                driftUp(fish, index: n, dx: -206, dy: -57, duration: 5.4)
            }
            for n in 0..<22 {
                let x = 363 + n * 71 % 272
                let size = 2 + n % 5
                let bubble = block(root, CGRect(x: x, y: 237, width: size, height: size), .clear)
                bubble.cornerRadius = CGFloat(size) / 2
                bubble.borderWidth = 1.5
                bubble.borderColor = (n.isMultiple(of: 2) ? NSColor.cyan : .white).cgColor
                driftUp(bubble, index: n, dx: CGFloat(n % 2 == 0 ? -23 : 27), dy: -224, duration: 6)
            }
        case .network:
            let arc = CGMutablePath()
            arc.move(to: CGPoint(x: 561, y: 106))
            arc.addCurve(
                to: CGPoint(x: 659, y: -6), control1: CGPoint(x: 436, y: 61),
                control2: CGPoint(x: 492, y: 45))
            for n in 0..<5 {
                let signal = block(root, CGRect(x: 0, y: 0, width: 5, height: 4), .white)
                signal.shadowColor = NSColor.cyan.cgColor
                signal.shadowOpacity = 1
                signal.shadowRadius = 3
                signal.shadowOffset = .zero
                let fly = CAKeyframeAnimation(keyPath: "position")
                fly.path = arc
                fly.calculationMode = .paced
                fly.duration = 2.4
                fly.timeOffset = Double(n) * 0.47
                fly.repeatCount = .infinity
                signal.add(fly, forKey: "signal")
            }
            for n in 0..<3 {
                let ring = block(root, CGRect(x: 358, y: 8, width: 54, height: 54), .clear)
                ring.borderColor = NSColor.cyan.cgColor
                ring.borderWidth = 1.8
                ring.cornerRadius = 27
                expand(ring, from: 0.2, to: 1.25, duration: 2.8, phase: Double(n) / 3)
            }
        case .disk:
            for n in 0..<10 {
                let size = 9 + n % 4 * 2
                let steam = block(
                    root, CGRect(x: 481, y: 90, width: size, height: size),
                    NSColor.white.withAlphaComponent(0.48))
                steam.cornerRadius = CGFloat(size / 2)
                driftUp(steam, index: n, dx: CGFloat(42 + n * 5), dy: -88, duration: 3.7)
            }
            for x in [436, 487] {
                let glow = block(root, CGRect(x: x - 7, y: 170, width: 14, height: 12), .white)
                glow.cornerRadius = 6
                glow.shadowColor = NSColor.yellow.cgColor
                glow.shadowRadius = 9
                glow.shadowOffset = .zero
                glow.shadowOpacity = 1
                fade(glow, duration: 3, phase: 0)
            }
        case .power:
            windFarm(root)
        }
    }

    private func driftUp(_ sprite: CALayer, index: Int, dx: CGFloat, dy: CGFloat, duration: Double) {
        let phase = (Double(index) * 0.618).truncatingRemainder(dividingBy: 1)
        let period = duration * (1 + Double(index % 5) * 0.15)
        move(sprite, from: 0, to: dx, axis: "x", duration: period, phase: phase)
        move(sprite, from: 0, to: dy, axis: "y", duration: period, phase: phase)
        fade(sprite, duration: period, phase: phase)
    }

    private func fade(_ sprite: CALayer, duration: Double, phase: Double) {
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = [0, 0.95, 0.7, 0]
        fade.keyTimes = [0, 0.15, 0.64, 1]
        fade.duration = duration
        fade.timeOffset = phase * duration
        fade.repeatCount = .infinity
        sprite.add(fade, forKey: "fade")
    }

    private func expand(_ sprite: CALayer, from: Double, to: Double, duration: Double, phase: Double = 0) {
        let animation = CABasicAnimation(keyPath: "transform.scale")
        animation.fromValue = from
        animation.toValue = to
        animation.duration = duration
        animation.timeOffset = duration * phase
        animation.repeatCount = .infinity
        sprite.add(animation, forKey: "expand")
        fade(sprite, duration: duration, phase: phase)
    }

    private func windFarm(_ root: CALayer) {
        // The still image includes blades, so a motion-disabled scene stays complete.
        guard let sky = DistrictHeader.sky?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
        let landscape = CALayer()
        landscape.anchorPoint = .zero
        landscape.bounds.size = CGSize(width: 1792, height: 592)
        landscape.setAffineTransform(CGAffineTransform(scaleX: 820.0 / 1792, y: 271.0 / 592))
        root.addSublayer(landscape)
        block(landscape, CGRect(x: 734, y: 106, width: 910, height: 200), .clear).contents = sky
        let turbines = [
            (790, 166, 48), (870, 192, 40), (941, 202, 43), (1331, 194, 53), (1571, 185, 43), (1274, 246, 34),
        ]
        for (n, turbine) in turbines.enumerated() {
            let (x, y, radius) = turbine
            let rotor = CAShapeLayer()
            rotor.position = CGPoint(x: x, y: y)
            let blades = CGMutablePath()
            let r = CGFloat(radius)
            for index in 0..<3 {
                let rotation = CGAffineTransform(rotationAngle: CGFloat(index) * .pi * 2 / 3)
                blades.addLines(
                    between: [
                        .zero, CGPoint(x: -5, y: -r * 0.34), CGPoint(x: 0, y: -r),
                        CGPoint(x: 3, y: -r), CGPoint(x: 4, y: -r * 0.25), .zero,
                    ],
                    transform: rotation)
            }
            rotor.path = blades
            rotor.fillColor = NSColor.white.cgColor
            rotor.lineWidth = 2.5
            rotor.strokeColor = NSColor(srgbRed: 0.39, green: 0.58, blue: 0.65, alpha: 0.95).cgColor
            landscape.addSublayer(rotor)
            let spin = CABasicAnimation(keyPath: "transform.rotation.z")
            spin.fromValue = 0
            spin.toValue = 2 * Double.pi
            spin.duration = Double(radius) / 8
            spin.timeOffset = Double(n) * 0.81
            spin.repeatCount = .infinity
            rotor.add(spin, forKey: "wind")
        }
    }
}
