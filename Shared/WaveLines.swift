// Added for YQcontrol (2026).

import SwiftUI

/// The ribbon of thin lines behind YQcontrol's dark cards, as heights over a unit-wide area.
enum WaveLines {
    /// The height of line `s` (0...1 across the ribbon) at `x` (0...1), at `time` seconds.
    /// `energy` around 1 is calm; more makes taller waves.
    static func height(line s: Double, x: Double, time: Double, energy: Double) -> Double {
        let twist: Double = sin(2 * .pi * (0.62 * x + 0.045 * time) + s * 2.3)
        let swell: Double = sin(2 * .pi * (1.15 * x - 0.031 * time) + s * 1.1 + 1.7)
        let ends: Double = sin(.pi * min(1, max(0, x * 0.9 + 0.05)))
        let ribbon: Double = 0.27 * twist * (0.35 + 0.65 * ends) + 0.10 * swell
        return 0.52 + energy * ribbon + 0.16 * (s - 0.5)
    }

    static func path(line s: Double, in size: CGSize, time: Double, energy: Double, steps: Int = 64) -> Path {
        var path = Path()
        for step in 0...steps {
            let x = Double(step) / Double(steps)
            let y = height(line: s, x: x, time: time, energy: energy)
            let point = CGPoint(x: x * size.width, y: y * size.height)
            if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        return path
    }

    /// Lines in the middle of the ribbon are the strongest.
    static func opacity(line s: Double) -> Double { 0.45 + 0.55 * sin(.pi * s) }

    static func draw(in context: GraphicsContext, size: CGSize, lines: Int, color: Color, time: Double, energy: Double) {
        for line in 0..<lines {
            let s = Double(line) / Double(max(1, lines - 1))
            let curve = path(line: s, in: size, time: time, energy: energy)
            context.stroke(curve, with: .color(color.opacity(opacity(line: s))), lineWidth: 0.8)
        }
    }
}
