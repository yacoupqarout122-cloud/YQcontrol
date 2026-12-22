// Added for YQcontrol (2026).

import Combine
import SwiftUI

/// How loud the microphone is, 0 to 1. Apart from the session, so ten changes a second redraw
/// only the views that move with the voice.
final class Loudness: ObservableObject {
    @Published var level: Float = 0
}

/// The moving ribbon of lines. It rises with the voice when given a `loudness`.
struct WaveField: View {
    var lines = 24
    var color = Color.white.opacity(0.34)
    var loudness: Loudness?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var energy = Energy()

    /// Follows the voice softly, a little each frame.
    private final class Energy {
        private var value = 1.0

        func follow(_ level: Float?) -> Double {
            let target = 1 + Double(level ?? 0) * 0.75
            value += (target - value) * 0.08
            return value
        }
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 60, paused: reduceMotion || scenePhase != .active)) { timeline in
            let time = reduceMotion ? 4 : timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 100_000)
            let height = energy.follow(loudness?.level)
            Canvas { context, size in
                WaveLines.draw(in: context, size: size, lines: lines, color: color, time: time, energy: height)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The page background: soft colours that drift, with a faint ribbon near the bottom.
struct LivingBackground: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    private static let colors: [Color] = [
        Theme.canvas, Theme.adaptive(0xE9F0FC, 0x17181E), Theme.adaptive(0xF3F0FD, 0x18161E),
        Theme.adaptive(0xEDF3FA, 0x14171B), Theme.adaptive(0xDCE7FA, 0x20232E), Theme.adaptive(0xF1F4FB, 0x15151A),
        Theme.adaptive(0xF2EFFC, 0x17151D), Theme.adaptive(0xE1F0F4, 0x182026), Theme.canvas,
    ]

    var body: some View {
        ZStack(alignment: .bottom) {
            TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion || scenePhase != .active)) { timeline in
                let time = reduceMotion ? 0 : timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 100_000)
                MeshGradient(width: 3, height: 3, points: Self.points(at: time), colors: Self.colors)
            }
            WaveField(lines: 16, color: Theme.ink.opacity(0.07))
                .frame(height: 340)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private static func points(at time: Double) -> [SIMD2<Float>] {
        func drift(_ speed: Double, _ offset: Double, _ reach: Double) -> Float {
            Float(0.5 + reach * sin(time * speed + offset))
        }
        let top = SIMD2<Float>(drift(0.31, 0, 0.18), 0)
        let left = SIMD2<Float>(0, drift(0.27, 1.3, 0.16))
        let middle = SIMD2<Float>(drift(0.23, 2.1, 0.26), drift(0.19, 0.4, 0.22))
        let right = SIMD2<Float>(1, drift(0.29, 3.2, 0.16))
        let bottom = SIMD2<Float>(drift(0.25, 4.0, 0.18), 1)
        return [SIMD2(0, 0), top, SIMD2(1, 0), left, middle, right, SIMD2(0, 1), bottom, SIMD2(1, 1)]
    }
}

/// Bars that show the last second and a half of the voice, newest on the right.
struct VoiceBars: View {
    let loudness: Loudness
    var isLive = true
    @Environment(\.scenePhase) private var scenePhase
    @State private var history = History()

    private final class History {
        private(set) var values = [Double](repeating: 0, count: 34)
        private var smooth = 0.0

        func next(_ level: Float) -> [Double] {
            smooth += (Double(level) - smooth) * 0.45
            values.removeFirst()
            values.append(smooth)
            return values
        }
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 24, paused: scenePhase != .active || !isLive)) { _ in
            let values = history.next(isLive ? loudness.level : 0)
            Canvas { context, size in
                let slot = size.width / CGFloat(values.count)
                for (index, value) in values.enumerated() {
                    let height = max(3, min(size.height, size.height * CGFloat(value) * 1.25))
                    let bar = CGRect(x: CGFloat(index) * slot + slot * 0.25, y: (size.height - height) / 2,
                                     width: slot * 0.5, height: height)
                    let fade = 0.25 + 0.75 * Double(index) / Double(values.count)
                    context.fill(Path(roundedRect: bar, cornerRadius: slot * 0.25), with: .color(.white.opacity(fade)))
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// Slides a view up into place when it appears, one after the other.
private struct Arrival: ViewModifier {
    let order: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHere = false

    func body(content: Content) -> some View {
        content
            .opacity(isHere ? 1 : 0)
            .offset(y: isHere || reduceMotion ? 0 : 22)
            .onAppear {
                withAnimation(.smooth(duration: 0.55).delay(0.05 * Double(order))) { isHere = true }
            }
    }
}

extension View {
    func arrives(_ order: Int) -> some View { modifier(Arrival(order: order)) }
}

/// Sinks a little under the finger.
struct PressStyle: ButtonStyle {
    var scale = 0.96

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1)
            .opacity(configuration.isPressed ? 0.88 : 1)
            .animation(.snappy(duration: 0.22), value: configuration.isPressed)
            .sensoryFeedback(.impact(weight: .light), trigger: configuration.isPressed) { _, pressed in pressed }
    }
}
