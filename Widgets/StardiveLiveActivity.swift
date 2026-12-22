// Modified for YQcontrol (2026): the new design.

import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

@main
struct StardiveWidgetsBundle: WidgetBundle {
    var body: some Widget {
        StardiveLiveActivity()
    }
}

struct StardiveLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: StardiveActivityAttributes.self) { context in
            LockScreenCard(state: context.state, startedAt: context.attributes.startedAt)
                .activityBackgroundTint(Tone.card)
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    PhaseDisc(phase: context.state.phase, size: 44)
                        .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.center) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("YQcontrol")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.white.opacity(0.65))
                        StateLine(state: context.state)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    SessionButton(state: context.state)
                        .frame(height: 44)
                        .padding(.trailing, 2)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    Text(context.state.heard.isEmpty ? "Say what you want done." : context.state.heard)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.white.opacity(0.75))
                        .lineLimit(2)
                        .contentTransition(.opacity)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 6)
                        .padding(.top, 4)
                }
            } compactLeading: {
                PhaseIcon(phase: context.state.phase)
                    .padding(.leading, 2)
            } compactTrailing: {
                if let until = context.state.until {
                    TimeLeft(until: until)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Tone.tint(for: context.state.phase))
                        .multilineTextAlignment(.trailing)
                        .frame(width: 42)
                } else {
                    Text(context.state.countdown.map { "\(context.state.label) \($0)" } ?? context.state.label)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Tone.tint(for: context.state.phase))
                        .lineLimit(1)
                        .contentTransition(.opacity)
                        .frame(maxWidth: 92)
                }
            } minimal: {
                PhaseIcon(phase: context.state.phase)
            }
            .keylineTint(Tone.tint(for: context.state.phase))
        }
    }
}

/// The app's charcoal and its soft colours, one for each phase.
private enum Tone {
    static let card = Color(red: 0.165, green: 0.165, blue: 0.176)

    static func tint(for phase: StardiveActivityAttributes.Phase) -> Color {
        switch phase {
        case .listening: Color(red: 0.65, green: 0.85, blue: 0.91)
        case .thinking: Color(red: 0.77, green: 0.76, blue: 0.97)
        case .acting: Color(red: 0.66, green: 0.80, blue: 1)
        case .confirming: Color(red: 1, green: 0.78, blue: 0.51)
        case .done: Color(red: 0.65, green: 0.89, blue: 0.72)
        case .error: Color(red: 1, green: 0.65, blue: 0.62)
        }
    }
}

private struct PhaseIcon: View {
    let phase: StardiveActivityAttributes.Phase

    var body: some View {
        Image(systemName: phase.symbol)
            .foregroundStyle(Tone.tint(for: phase))
            .contentTransition(.symbolEffect(.replace))
    }
}

private struct PhaseDisc: View {
    let phase: StardiveActivityAttributes.Phase
    let size: CGFloat

    var body: some View {
        Image(systemName: phase.symbol)
            .font(.system(size: size * 0.42, weight: .bold))
            .foregroundStyle(Tone.card)
            .contentTransition(.symbolEffect(.replace))
            .frame(width: size, height: size)
            .background(Tone.tint(for: phase), in: .circle)
    }
}

/// Runs down by itself, without an update from the app.
private struct TimeLeft: View {
    let until: Date

    var body: some View {
        Text(timerInterval: min(Date.now, until)...until, countsDown: true, showsHours: false).monospacedDigit()
    }
}

/// What it is doing, and how long until the next round of a loop or the end of a wait.
private struct StateLine: View {
    let state: StardiveActivityAttributes.ContentState

    var body: some View {
        HStack(spacing: 6) {
            Text(state.label)
                .lineLimit(1)
                .contentTransition(.opacity)
            if let until = state.until {
                TimeLeft(until: until)
                    .foregroundStyle(Tone.tint(for: state.phase))
                    .frame(maxWidth: 64, alignment: .leading)
            }
        }
        .font(.headline.weight(.bold))
        .foregroundStyle(.white)
    }
}

/// Cancel while a risky action counts down; otherwise Stop, which ends the session.
private struct SessionButton: View {
    let state: StardiveActivityAttributes.ContentState

    var body: some View {
        if let seconds = state.countdown {
            Button(intent: CancelConfirmationIntent()) {
                HStack(spacing: 7) {
                    CrossMark(size: 9, weight: 2.2, color: Tone.card)
                    Text("Cancel \(seconds)").contentTransition(.numericText(countsDown: true))
                }
                .font(.caption.weight(.bold))
                .foregroundStyle(Tone.card)
                .padding(.horizontal, 14)
                .frame(height: 40)
                    .background(Tone.tint(for: .confirming), in: .capsule)
            }
            .buttonStyle(.plain)
        } else {
            Button(intent: StopSessionIntent()) {
                HStack(spacing: 7) {
                    StopMark(size: 11)
                    Text("Stop")
                }
                .font(.caption.weight(.bold))
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .frame(height: 40)
                    .background(.white.opacity(0.18), in: .capsule)
            }
            .buttonStyle(.plain)
        }
    }
}

private struct LockScreenCard: View {
    let state: StardiveActivityAttributes.ContentState
    let startedAt: Date

    /// Moves the ribbon a little with every change of state.
    private var time: Double {
        Double(state.label.unicodeScalars.reduce(0) { $0 + Int($1.value) } % 17) + Double(state.countdown ?? 0) * 0.4
    }

    var body: some View {
        HStack(spacing: 14) {
            PhaseDisc(phase: state.phase, size: 48)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text("YQcontrol")
                    Text(startedAt, style: .timer).monospacedDigit()
                }
                .font(.caption2.weight(.medium))
                .foregroundStyle(.white.opacity(0.65))
                StateLine(state: state)
                if !state.heard.isEmpty {
                    Text(state.heard)
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.75))
                        .lineLimit(2)
                        .contentTransition(.opacity)
                }
            }
            Spacer(minLength: 8)
            SessionButton(state: state)
        }
        .padding(18)
        .background {
            Canvas { context, size in
                WaveLines.draw(in: context, size: size, lines: 16, color: .white.opacity(0.2), time: time, energy: 1.1)
            }
        }
    }
}
