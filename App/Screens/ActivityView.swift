// Added for YQcontrol (2026).

import SwiftUI

/// The last seven days as a timeline.
struct ActivityView: View {
    @ObservedObject var history: History
    @EnvironmentObject private var session: SessionController
    @State private var day = Calendar.current.startOfDay(for: .now)
    @Namespace private var space

    private var days: [Date] {
        let today = Calendar.current.startOfDay(for: .now)
        return (0..<History.days).reversed().compactMap { Calendar.current.date(byAdding: .day, value: -$0, to: today) }
    }

    private var entries: [History.Entry] {
        history.entries.filter { Calendar.current.isDate($0.at, inSameDayAs: day) }
    }

    private var title: String {
        if Calendar.current.isDateInToday(day) { return "Today" }
        if Calendar.current.isDateInYesterday(day) { return "Yesterday" }
        return day.formatted(.dateTime.weekday(.wide))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                PageTitle(kicker: day.formatted(.dateTime.day().month(.wide).year()), title: title) {
                    IconDisc(symbol: "clock.arrow.circlepath", size: 50, fill: Theme.card, tint: .white)
                }
                .contentTransition(.opacity)
                .arrives(0)

                dayPicker.arrives(1)

                if entries.isEmpty {
                    empty.arrives(2)
                } else {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                            TimelineRow(entry: entry, isFirst: index == 0, isLast: index == entries.count - 1,
                                        loudness: session.loudness)
                                .contextMenu {
                                    Button("Do it again", systemImage: "arrow.clockwise") {
                                        Task { await session.send(typed: entry.text) }
                                    }
                                    Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = entry.text }
                                    Button("Remove", systemImage: "trash", role: .destructive) { history.remove(entry.id) }
                                }
                                .arrives(min(index, 6) + 2)
                                .transition(.opacity)
                        }
                    }
                    .id(day)
                    .transition(.opacity.combined(with: .offset(y: 14)))
                }
            }
            .padding(.horizontal, 18)
            .padding(.bottom, BottomBar.height + 12)
        }
        .scrollIndicators(.hidden)
        .animation(.smooth(duration: 0.4), value: history.entries)
    }

    private var dayPicker: some View {
        HStack(spacing: 0) {
            ForEach(days, id: \.self) { date in
                let isChosen = date == day
                Button {
                    withAnimation(.smooth(duration: 0.36)) { day = date }
                } label: {
                    VStack(spacing: 7) {
                        Text(date.formatted(.dateTime.day()))
                            .font(.yq(14, .semibold))
                        Text(date.formatted(.dateTime.weekday(.abbreviated)))
                            .font(.yq(11, .medium, relativeTo: .caption2))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        Circle()
                            .fill(isChosen ? Theme.onSolid : Theme.ink.opacity(0.55))
                            .frame(width: 5, height: 5)
                            .opacity(hasEntries(on: date) || isChosen ? 1 : 0)
                    }
                    .foregroundStyle(isChosen ? Theme.onSolid : Theme.quiet)
                    .padding(.vertical, 13)
                    .frame(maxWidth: .infinity)
                    .background {
                        if isChosen {
                            RoundedRectangle(cornerRadius: 22, style: .continuous)
                                .fill(Theme.solid)
                                .shadow(color: .black.opacity(0.24), radius: 12, y: 8)
                                .matchedGeometryEffect(id: "day", in: space)
                        }
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(PressStyle(scale: 0.92))
                .accessibilityLabel(date.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                .accessibilityAddTraits(isChosen ? .isSelected : [])
            }
        }
        .sensoryFeedback(.selection, trigger: day)
    }

    private func hasEntries(on date: Date) -> Bool {
        history.entries.contains { Calendar.current.isDate($0.at, inSameDayAs: date) }
    }

    private var empty: some View {
        VStack(spacing: 14) {
            IconDisc(symbol: "moon.zzz.fill", size: 64, fill: Theme.mist, tint: Theme.ink)
            Text("Nothing on this day")
                .font(.yq(17, .bold, relativeTo: .headline))
                .foregroundStyle(Theme.ink)
            Text("What you ask for shows up here for seven days. It stays on this iPhone.")
                .font(.yq(13, .medium, relativeTo: .footnote))
                .foregroundStyle(Theme.quiet)
                .multilineTextAlignment(.center)
        }
        .padding(28)
        .frame(maxWidth: .infinity)
        .paperCard(radius: 28)
    }
}

private struct TimelineRow: View {
    let entry: History.Entry
    let isFirst: Bool
    let isLast: Bool
    let loudness: Loudness
    @State private var isDrawn = false

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(spacing: 5) {
                node
                if !isLast {
                    Capsule()
                        .fill(Theme.ink.opacity(0.85))
                        .frame(width: 2.5)
                        .frame(maxHeight: .infinity)
                        .scaleEffect(y: isDrawn ? 1 : 0, anchor: .top)
                }
            }
            .frame(width: 20)
            .padding(.top, isFirst ? 6 : 3)

            Group {
                if isFirst {
                    DarkCard(radius: 26, loudness: entry.state == .running ? loudness : nil, isCalm: true) { words(isDark: true).padding(18) }
                        .padding(.bottom, 22)
                } else {
                    words(isDark: false)
                        .padding(.leading, 6)
                        .padding(.bottom, isLast ? 8 : 30)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .contentShape(.rect)
        .onAppear { withAnimation(.smooth(duration: 0.7).delay(0.25)) { isDrawn = true } }
    }

    private var node: some View {
        ZStack {
            Circle().strokeBorder(Theme.ink, lineWidth: 2.5)
            if isFirst { Circle().fill(Theme.ink).padding(4.5) }
        }
        .frame(width: 18, height: 18)
        .accessibilityHidden(true)
    }

    private func words(isDark: Bool) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(entry.text)
                    .font(.yq(isDark ? 18 : 16, .bold, relativeTo: .headline))
                    .foregroundStyle(isDark ? .white : Theme.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(entry.at.formatted(date: .omitted, time: .shortened))
                    .font(.yq(12, .medium, relativeTo: .caption))
                    .foregroundStyle(isDark ? .white.opacity(0.78) : Theme.quiet)
                    .fixedSize()
            }
            HStack(alignment: .center, spacing: 10) {
                Text(entry.summary)
                    .font(.yq(13, .medium, relativeTo: .footnote))
                    .foregroundStyle(isDark ? .white.opacity(0.78) : Theme.quiet)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if isDark {
                    Image(systemName: entry.typed ? "keyboard.fill" : "mic.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.7))
                        .accessibilityLabel(entry.typed ? "Typed" : "Spoken")
                    Image(systemName: entry.symbol)
                        .font(.system(size: 13, weight: .heavy))
                        .foregroundStyle(Theme.coal)
                        .contentTransition(.symbolEffect(.replace))
                        .frame(width: 34, height: 34)
                        .background(.white, in: .rect(cornerRadius: 11, style: .continuous))
                        .accessibilityHidden(true)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}
