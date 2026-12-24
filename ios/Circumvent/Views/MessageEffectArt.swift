import SwiftUI

/// One frame of an effect that plays over the chat. Everything follows from the time and fixed
/// random numbers, so nothing has to be kept from one frame to the next.
struct MessageEffectFrame: View {
    let effect: MessageEffect
    /// Seconds since the start.
    let time: Double
    /// Spotlight: the message to light up.
    var litFrame: CGRect?
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Canvas { context, size in
            var art = MessageEffectArt(context: context, size: size, time: time, isDark: colorScheme == .dark)
            art.draw(effect, litFrame: litFrame)
        }
    }
}

private struct MessageEffectArt {
    var context: GraphicsContext
    let size: CGSize
    let time: Double
    let isDark: Bool

    /// Random numbers from 0 to 1 for one piece of an effect.
    private struct Speck {
        let a, b, c, d: Double
    }

    private static let specks: [Speck] = {
        var state: UInt64 = 187
        func next() -> Double {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return Double((z ^ (z >> 31)) >> 11) / Double(1 << 53)
        }
        return (0..<160).map { _ in Speck(a: next(), b: next(), c: next(), d: next()) }
    }()

    private static let colors: [Color] = [
        Color(red: 1, green: 0.27, blue: 0.33), Color(red: 1, green: 0.62, blue: 0.1),
        Color(red: 1, green: 0.85, blue: 0.2), Color(red: 0.2, green: 0.8, blue: 0.4),
        Color(red: 0.2, green: 0.6, blue: 1), Color(red: 0.7, green: 0.35, blue: 0.95)
    ]

    private static func color(_ index: Int) -> Color { colors[index % colors.count] }

    private var width: Double { size.width }
    private var height: Double { size.height }

    mutating func draw(_ effect: MessageEffect, litFrame: CGRect?) {
        // In quickly, out gently.
        context.opacity = min(1, max(0, time / 0.15)) * min(1, max(0, (effect.duration - time) / 0.5))
        switch effect {
        case .confetti: confetti()
        case .balloons: balloons()
        case .fireworks: fireworks()
        case .boom: boom()
        case .hearts: hearts()
        case .kiss: kisses()
        case .lasers: lasers()
        case .disco: disco()
        case .snow: snow()
        case .stars: stars()
        case .spotlight: spotlight(litFrame)
        case .shout, .slam, .invisibleInk: break
        }
    }

    /// Darkens the chat so that light shows up on it.
    private func dim(_ amount: Double) {
        context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.black.opacity(amount)))
    }

    private func circle(_ x: Double, _ y: Double, _ radius: Double) -> Path {
        Path(ellipseIn: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2))
    }

    // MARK: Celebration

    private func confetti() {
        for (index, speck) in Self.specks.prefix(130).enumerated() {
            let t = time - speck.a * 0.8
            guard t > 0 else { continue }
            var piece = context
            piece.translateBy(
                x: speck.c * width + sin(t * (2 + speck.d * 2) + speck.b * 6) * 18,
                y: -20 + t * height * (0.35 + speck.b * 0.35)
            )
            piece.rotate(by: .radians(t * (speck.d * 6 - 3) + speck.c * 6))
            // Flutters: seen from the side it is thin.
            piece.scaleBy(x: cos(t * (4 + speck.b * 5)), y: 1)
            let path = index % 4 == 0
                ? Path(ellipseIn: CGRect(x: -4, y: -4, width: 8, height: 8))
                : Path(CGRect(x: -4, y: -6, width: 8, height: 12))
            piece.fill(path, with: .color(Self.color(index)))
        }
    }

    private func balloons() {
        let count = 16
        for (index, speck) in Self.specks.prefix(count).enumerated() {
            let t = time - speck.a * 1.2
            guard t > 0 else { continue }
            let radius = 20 + speck.d * 12
            var balloon = context
            balloon.translateBy(
                x: (Double(index * 7 % count) + 0.5) / Double(count) * width + sin(t * 1.6 + speck.c * 6) * 10,
                y: height + radius * 1.3 - t * height * (0.45 + speck.b * 0.3)
            )
            balloon.rotate(by: .radians(sin(t * 1.6 + speck.c * 6) * 0.08))
            var string = Path()
            string.move(to: CGPoint(x: 0, y: radius * 1.2))
            string.addCurve(
                to: CGPoint(x: 0, y: radius * 3), control1: CGPoint(x: 8, y: radius * 1.8),
                control2: CGPoint(x: -8, y: radius * 2.4)
            )
            balloon.stroke(string, with: .color(.gray), lineWidth: 1)
            let color = Self.color(index)
            var knot = Path()
            knot.addLines([
                CGPoint(x: 0, y: radius * 1.12), CGPoint(x: -4, y: radius * 1.3), CGPoint(x: 4, y: radius * 1.3)
            ])
            balloon.fill(knot, with: .color(color))
            balloon.fill(
                Path(ellipseIn: CGRect(x: -radius, y: -radius * 1.2, width: radius * 2, height: radius * 2.4)),
                with: .radialGradient(
                    Gradient(colors: [.white.opacity(0.75), color, color]),
                    center: CGPoint(x: -radius * 0.35, y: -radius * 0.55), startRadius: 0, endRadius: radius * 1.6
                )
            )
        }
    }

    private func fireworks() {
        dim(0.35)
        for (index, speck) in Self.specks.prefix(7).enumerated() {
            let t = time - Double(index) * 0.36
            guard t > 0, t < 1.3 else { continue }
            let center = CGPoint(x: (0.15 + speck.a * 0.7) * width, y: (0.12 + speck.b * 0.45) * height)
            let reach = min(width, height) * (0.25 + speck.c * 0.15)
            var sparks = context
            sparks.opacity *= 1 - t / 1.3
            func point(_ angle: Double, _ part: Double, at t: Double) -> CGPoint {
                let radius = reach * part * (1 - exp(-3 * max(0, t)))
                return CGPoint(x: center.x + cos(angle) * radius, y: center.y + sin(angle) * radius + 45 * t * t)
            }
            for spark in 0..<44 {
                let angle = Double(spark) / 44 * 2 * .pi
                let part = spark % 2 == 0 ? 1 : 0.6
                var streak = Path()
                streak.move(to: point(angle, part, at: t - 0.09))
                streak.addLine(to: point(angle, part, at: t))
                sparks.stroke(
                    streak, with: .color(spark % 2 == 0 ? Self.color(index) : Self.color(index + 2)),
                    style: StrokeStyle(lineWidth: 3, lineCap: .round)
                )
            }
        }
    }

    private func boom() {
        let center = CGPoint(x: width / 2, y: height * 0.5)
        context.fill(
            Path(CGRect(origin: .zero, size: size)),
            with: .color(Color(red: 1, green: 0.85, blue: 0.5).opacity(max(0, 0.7 * (1 - time / 0.35))))
        )
        let spread = 1 - exp(-3.5 * time)
        let reach = max(width, height) * 0.7
        var ring = context
        ring.opacity *= max(0, 1 - time / 0.8)
        ring.stroke(circle(center.x, center.y, reach * spread), with: .color(.orange), lineWidth: 14 * (1 - spread) + 2)
        let fire: [Color] = [.red, .orange, .yellow, Color(white: 0.45)]
        for (index, speck) in Self.specks.prefix(110).enumerated() {
            let angle = speck.a * 2 * .pi
            let radius = reach * spread * (0.15 + speck.b * 0.85)
            let shrink = max(0, 1 - time / 1.4)
            context.fill(
                circle(center.x + cos(angle) * radius, center.y + sin(angle) * radius + 90 * time * time, (3 + speck.c * 9) * shrink),
                with: .color(fire[index % fire.count])
            )
        }
    }

    // MARK: Love

    private func emoji(_ text: String) -> GraphicsContext.ResolvedText {
        context.resolve(Text(verbatim: text).font(.system(size: 48)))
    }

    private func hearts() {
        let heart = emoji("❤️")
        for speck in Self.specks.prefix(28) {
            let t = time - speck.a * 1.5
            guard t > 0 else { continue }
            var copy = context
            copy.translateBy(
                x: speck.c * width + sin(t * 2.4 + speck.d * 6) * 16,
                y: height + 30 - t * height * (0.35 + speck.b * 0.25)
            )
            let scale = 0.4 + speck.d * 0.7
            copy.scaleBy(x: scale, y: scale)
            copy.draw(heart, at: .zero)
        }
    }

    private func kisses() {
        let kiss = emoji("💋")
        for (index, speck) in Self.specks.prefix(16).enumerated() {
            let t = time - speck.a * 1.2
            guard t > 0 else { continue }
            var copy = context
            copy.translateBy(
                x: -40 + t * (width + 80) * (0.36 + speck.b * 0.25),
                y: (Double(index * 5 % 16) + 0.5) / 16 * height + sin(t * 2.2 + speck.d * 6) * 22
            )
            copy.rotate(by: .radians(sin(t * 2 + speck.c * 6) * 0.35))
            let scale = 0.6 + speck.c * 0.6
            copy.scaleBy(x: scale, y: scale)
            copy.draw(kiss, at: .zero)
        }
    }

    // MARK: Party

    private func lasers() {
        dim(0.5)
        let neon: [Color] = [
            Color(red: 0.2, green: 1, blue: 0.4), Color(red: 1, green: 0.2, blue: 0.5),
            Color(red: 0.3, green: 0.7, blue: 1), Color(red: 1, green: 0.9, blue: 0.2)
        ]
        let length = width + height
        for (index, speck) in Self.specks.prefix(12).enumerated() {
            let isLeft = index % 2 == 0
            let origin = CGPoint(x: isLeft ? 0 : width, y: height)
            let lean = 0.75 + sin(time * (1.4 + speck.a * 1.2) + speck.b * 6) * 0.65
            let angle = isLeft ? -lean : lean - .pi
            var beam = Path()
            beam.move(to: origin)
            beam.addLine(to: CGPoint(x: origin.x + cos(angle) * length, y: origin.y + sin(angle) * length))
            let color = neon[index % neon.count]
            context.stroke(beam, with: .color(color.opacity(0.25)), lineWidth: 12)
            context.stroke(beam, with: .color(color), lineWidth: 3)
            context.stroke(beam, with: .color(.white.opacity(0.8)), lineWidth: 1)
        }
    }

    private func disco() {
        dim(0.25)
        // Two color changes a second, each a soft fade. Three flashes a second and more can
        // set off seizures.
        let step = time * 2
        let part = step - step.rounded(.down)
        let screen = Path(CGRect(origin: .zero, size: size))
        context.fill(screen, with: .color(Self.color(Int(step)).opacity(0.35 * (1 - part))))
        context.fill(screen, with: .color(Self.color(Int(step) + 1).opacity(0.35 * part)))
        for (index, speck) in Self.specks.prefix(26).enumerated() {
            let turn = time * (0.5 + speck.a * 0.5) + speck.b * 2 * .pi
            let x = width * (0.5 + cos(turn) * (0.15 + speck.c * 0.45))
            let y = height * (0.5 + sin(turn * 0.8) * (0.15 + speck.d * 0.45))
            let radius = 14 + speck.a * 22
            context.fill(circle(x, y, radius), with: .radialGradient(
                Gradient(colors: [.white.opacity(0.8), Self.color(index).opacity(0.5), .clear]),
                center: CGPoint(x: x, y: y), startRadius: 0, endRadius: radius
            ))
        }
        var ball = context
        ball.translateBy(x: width / 2, y: -50 + 100 * min(1, time / 0.5))
        ball.scaleBy(x: 1.6, y: 1.6)
        ball.draw(emoji("🪩"), at: .zero)
    }

    // MARK: Cozy

    private func snow() {
        // White doesn't show on a light chat.
        let color = isDark ? Color.white : Color(red: 0.5, green: 0.7, blue: 0.95)
        for speck in Self.specks {
            let t = time - speck.a * 2
            guard t > 0 else { continue }
            context.fill(
                circle(
                    speck.c * width + sin(t * 1.2 + speck.d * 6) * 22,
                    -10 + t * height * (0.22 + speck.b * 0.2),
                    2 + speck.d * 3.5
                ),
                with: .color(color.opacity(0.6 + speck.b * 0.4))
            )
        }
    }

    private func stars() {
        dim(0.4)
        for (index, speck) in Self.specks.prefix(60).enumerated() {
            let glow = pow(max(0, sin(time * (1.6 + speck.a * 1.6) + speck.b * 6)), 2)
            var star = context
            star.opacity *= glow
            star.translateBy(x: speck.c * width, y: speck.d * height)
            let long = 7 + speck.a * 12
            let short = long * 0.2
            var path = Path()
            path.addLines((0..<8).map { corner in
                let radius = corner % 2 == 0 ? long : short
                let angle = Double(corner) * .pi / 4
                return CGPoint(x: cos(angle) * radius, y: sin(angle) * radius)
            })
            path.closeSubpath()
            star.fill(path, with: .color(index % 3 == 0 ? .white : Color(red: 1, green: 0.87, blue: 0.4)))
        }
    }

    // MARK: Surprise

    private func spotlight(_ litFrame: CGRect?) {
        var shade = Path(CGRect(origin: .zero, size: size).insetBy(dx: -60, dy: -60))
        if let litFrame {
            shade.addRoundedRect(in: litFrame.insetBy(dx: -16, dy: -14), cornerSize: CGSize(width: 28, height: 28))
        }
        context.drawLayer { layer in
            layer.addFilter(.blur(radius: 8))
            layer.fill(shade, with: .color(.black.opacity(0.78)), style: FillStyle(eoFill: true))
        }
    }
}
