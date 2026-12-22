// Added for YQcontrol (2026).

import AVFoundation
import SwiftUI

struct HomeView: View {
    let show: (Page) -> Void
    @EnvironmentObject private var session: SessionController
    @State private var typed = ""
    @FocusState private var typing: Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                VStack(spacing: -28) {
                    HomeHeader()
                    CommandField(text: $typed, typing: $typing, send: { send(typed) })
                        .padding(.horizontal, 18)
                }
                .arrives(0)

                SetupCard(show: show).arrives(1)
                LanguageCard().arrives(1)

                VStack(alignment: .leading, spacing: 14) {
                    SectionTitle(title: "Quick actions")
                    QuickActions(run: { send($0) }).padding(.horizontal, -18)
                }
                .arrives(2)

                RecentCommands(history: session.history, showAll: { show(.activity) }, reuse: reuse)
                    .arrives(3)
            }
            .padding(.horizontal, 18)
            .padding(.top, 8)
            .padding(.bottom, BottomBar.height + 12)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
    }

    private func reuse(_ text: String) {
        typed = text
        typing = true
    }

    private func send(_ text: String) {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !session.isStarting, !session.isStopping else { return }
        // The keyboard would cover the screen the task is about to use.
        typing = false
        typed = ""
        Task {
            if await !session.send(typed: text), typed.isEmpty { typed = text }
        }
    }
}

/// The charcoal card at the top: a greeting, or what the session is doing.
private struct HomeHeader: View {
    @EnvironmentObject private var session: SessionController

    private var isLive: Bool { session.isRunning || session.isStarting || session.isStopping }

    private var greeting: String {
        switch Calendar.current.component(.hour, from: .now) {
        case 5..<12: "Good morning"
        case 12..<18: "Good afternoon"
        default: "Good evening"
        }
    }

    var body: some View {
        DarkCard(radius: 34, loudness: session.loudness) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 7) {
                        Text(isLive ? "YQcontrol is on" : greeting)
                            .font(.yq(14, .medium, relativeTo: .subheadline))
                            .foregroundStyle(.white.opacity(0.74))
                            .contentTransition(.opacity)
                        Text(isLive ? session.label : "What should I do\non your iPhone?")
                            .font(.yq(26, .bold, relativeTo: .title))
                            .fixedSize(horizontal: false, vertical: true)
                            .contentTransition(.opacity)
                            .accessibilityAddTraits(.isHeader)
                    }
                    Spacer(minLength: 12)
                    ZStack {
                        if isLive {
                            IconDisc(symbol: session.phase.symbol, size: 50, fill: Theme.tint(for: session.phase))
                                .transition(.scale(scale: 0.6).combined(with: .opacity))
                        } else {
                            BrandMark(size: 50, isLit: session.helperIsRunning)
                                .transition(.scale(scale: 0.6).combined(with: .opacity))
                        }
                    }
                }

                if isLive {
                    LiveDetails().transition(.opacity.combined(with: .offset(y: 10)))
                } else {
                    HelperLine().padding(.top, 20).transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 22)
            .padding(.top, 24)
            .padding(.bottom, 52)
        }
        .animation(.smooth(duration: 0.45), value: isLive)
        .animation(.smooth(duration: 0.3), value: session.label)
        .animation(.smooth(duration: 0.3), value: session.countdown)
    }
}

/// Whether iCTRL is on, with its switch.
private struct HelperLine: View {
    @EnvironmentObject private var session: SessionController

    var body: some View {
        HStack(spacing: 9) {
            Circle()
                .fill(session.helperIsRunning ? Theme.tint(for: .done) : .white.opacity(0.4))
                .frame(width: 8, height: 8)
            Text(session.helperIsRunning ? "iCTRL is on" : "iCTRL opens when you start")
                .font(.yq(13, .medium, relativeTo: .footnote))
                .foregroundStyle(.white.opacity(0.85))
            Spacer()
            if session.helperIsRunning {
                Button("Turn off") { Task { await session.turnOffHelper() } }
                    .font(.yq(12, .semibold, relativeTo: .caption))
                    .padding(.horizontal, 14)
                    .frame(minHeight: 34)
                    .background(.white.opacity(0.16), in: .capsule)
                    .buttonStyle(PressStyle())
                    .accessibilityLabel("Turn off iCTRL")
                    .accessibilityIdentifier("turn-off-helper")
                    .transition(.opacity)
            }
        }
        .frame(minHeight: 34)
        .animation(.smooth, value: session.helperIsRunning)
    }
}

/// The live part: what was heard, the voice, and Cancel while a risky action counts down.
private struct LiveDetails: View {
    @EnvironmentObject private var session: SessionController

    private var line: String {
        if !session.heard.isEmpty { return session.heard }
        return session.isRunning ? "Say what you want done." : "One moment."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(line)
                .font(.yq(15, .medium))
                .foregroundStyle(.white.opacity(0.82))
                .lineLimit(3)
                .contentTransition(.opacity)
                .animation(.smooth(duration: 0.25), value: line)

            if let seconds = session.countdown {
                HStack(spacing: 14) {
                    Text("\(seconds)")
                        .font(.yq(24, .bold, relativeTo: .title2))
                        .monospacedDigit()
                        .contentTransition(.numericText(countsDown: true))
                        .frame(width: 54, height: 54)
                        .overlay {
                            Circle()
                                .trim(from: 0, to: CGFloat(seconds) / 3)
                                .stroke(Theme.tint(for: .confirming), style: StrokeStyle(lineWidth: 4, lineCap: .round))
                                .rotationEffect(.degrees(-90))
                        }
                        .animation(.smooth(duration: 0.5), value: seconds)
                    Button("Cancel") { Task { await session.cancelConfirmation() } }
                        .buttonStyle(SolidButtonStyle(fill: .white, text: Theme.coal))
                        .accessibilityIdentifier("cancel-action")
                }
                .transition(.opacity.combined(with: .scale(scale: 0.94, anchor: .leading)))
            } else if let until = session.until {
                RoundClock(until: until).transition(.opacity)
            } else {
                VoiceBars(loudness: session.loudness, isLive: session.isRunning && session.listens)
                    .frame(height: 30)
                    .transition(.opacity)
            }
        }
        .padding(.top, 16)
    }
}

/// The time left until the next round of a loop, or until the end of a wait.
private struct RoundClock: View {
    let until: Date
    @State private var began = Date.now

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.2)) { context in
            let left = max(0, until.timeIntervalSince(context.date))
            let whole = max(0.5, until.timeIntervalSince(began))
            HStack(spacing: 14) {
                Text(left < 100 ? "\(Int(left.rounded(.up)))" : Duration.seconds(left).formatted(.time(pattern: .minuteSecond)))
                    .font(.yq(left < 100 ? 22 : 13, .bold, relativeTo: .title2))
                    .monospacedDigit()
                    .contentTransition(.numericText(countsDown: true))
                    .frame(width: 54, height: 54)
                    .overlay {
                        Circle().stroke(.white.opacity(0.16), lineWidth: 4)
                        Circle()
                            .trim(from: 0, to: min(1, left / whole))
                            .stroke(Theme.tint(for: .acting), style: StrokeStyle(lineWidth: 4, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                    }
                    .animation(.linear(duration: 0.2), value: left)
                Text("Say “stop” to hold it.")
                    .font(.yq(13, .medium, relativeTo: .footnote))
                    .foregroundStyle(.white.opacity(0.76))
            }
        }
        .onChange(of: until) { began = .now }
    }
}

private struct CommandField: View {
    @Binding var text: String
    var typing: FocusState<Bool>.Binding
    let send: () -> Void
    @EnvironmentObject private var session: SessionController

    private var isEmpty: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "text.cursor")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Theme.quiet)
                .accessibilityHidden(true)
            TextField("", text: $text, prompt: Text("Type a command").foregroundStyle(Theme.quiet))
                .font(.yq(15, .medium))
                .foregroundStyle(Theme.ink)
                .focused(typing)
                .submitLabel(.send)
                .onSubmit { send() }
                .accessibilityLabel("Type a command")
                .accessibilityIdentifier("command-field")
            Button { send() } label: {
                Image(systemName: "arrow.up")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(Theme.onSolid)
                    .frame(width: 44, height: 44)
                    .background(Theme.solid.opacity(isEmpty ? 0.32 : 1), in: .rect(cornerRadius: 14, style: .continuous))
            }
            .buttonStyle(PressStyle(scale: 0.9))
            .disabled(isEmpty)
            .animation(.smooth(duration: 0.25), value: isEmpty)
            .accessibilityLabel("Send")
            .accessibilityIdentifier("send-command")
        }
        .padding(.leading, 18)
        .padding(.trailing, 7)
        .frame(minHeight: 58)
        .paperCard(radius: 20, fill: Theme.field)
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(Theme.ring, lineWidth: 2)
                .opacity(typing.wrappedValue ? 1 : 0)
        }
        .animation(.smooth(duration: 0.25), value: typing.wrappedValue)
        .disabled(session.isStarting || session.isStopping)
    }
}

/// What is still missing before the first command works. Gone once everything is there.
private struct SetupCard: View {
    let show: (Page) -> Void
    @EnvironmentObject private var session: SessionController
    @Environment(\.scenePhase) private var scenePhase
    @State private var steps: [(title: String, isDone: Bool)] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if steps.contains(where: { !$0.isDone }) {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Finish setting up")
                        .font(.yq(17, .bold, relativeTo: .headline))
                        .foregroundStyle(Theme.ink)
                    ForEach(steps, id: \.title) { step in
                        HStack(spacing: 12) {
                            CheckBox(symbol: step.isDone ? "checkmark" : nil)
                            Text(step.title)
                                .font(.yq(14, .medium))
                                .foregroundStyle(step.isDone ? Theme.quiet : Theme.ink)
                        }
                    }
                    Button("Add your key") { show(.settings) }
                        .buttonStyle(SolidButtonStyle())
                        .opacity(steps.first?.isDone == true ? 0 : 1)
                        .frame(height: steps.first?.isDone == true ? 0 : nil)
                }
                .padding(18)
                .frame(maxWidth: .infinity, alignment: .leading)
                .paperCard(radius: 24, fill: Theme.mist)
            }
        }
        .animation(.smooth, value: steps.filter(\.isDone).count)
        .onAppear(perform: check)
        .onChange(of: scenePhase) { check() }
        .onChange(of: session.isRunning) { check() }
    }

    private func check() {
        steps = [
            ("Save your OpenRouter key in Settings", SecretStore.get(.openrouter) != nil),
            ("Tap Talk and allow the microphone", AVAudioApplication.shared.recordPermission == .granted),
            ("Allow the pairing request from iCTRL", SecretStore.get(.runner) != nil),
        ]
    }
}

/// The square box of the design, ticked, marked or empty.
struct CheckBox: View {
    var symbol: String?
    var fill = Theme.solid

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(symbol == nil ? Color.clear : fill)
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(symbol == nil ? Theme.quiet : .clear, lineWidth: 2)
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 12, weight: .heavy))
                    .foregroundStyle(Theme.onSolid)
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .frame(width: 26, height: 26)
        .accessibilityHidden(true)
    }
}

/// Asks once which languages the user speaks. Afterwards the choice is on the Voice & AI page.
private struct LanguageCard: View {
    @AppStorage(SpokenLanguage.key) private var chosen = ""
    @EnvironmentObject private var session: SessionController

    var body: some View {
        VStack(spacing: 0) {
            if chosen.isEmpty, session.canConfigure {
                VStack(alignment: .leading, spacing: 12) {
                    SectionTitle(title: "What do you speak?")
                    LanguageChoices().paperCard(radius: 24)
                }
                .transition(.opacity.combined(with: .scale(scale: 0.97)))
            }
        }
        .animation(.smooth(duration: 0.4), value: chosen)
    }
}

// MARK: - Quick actions

private struct QuickAction: Identifiable {
    let symbol: String
    let title: String
    let detail: String
    let command: String
    var id: String { title }

    static let all = [
        QuickAction(symbol: "camera.fill", title: "Camera", detail: "Open it, ready\nto shoot", command: "Open Camera"),
        QuickAction(symbol: "repeat", title: "Loop", detail: "Next video every\n10 seconds", command: "Every 10 seconds scroll to the next video"),
        QuickAction(symbol: "square.stack.3d.up.slash.fill", title: "Close all", detail: "All apps, then\nmyself", command: "Remove all the background apps"),
        QuickAction(symbol: "timer", title: "Timer", detail: "Start ten\nminutes", command: "Set a timer for 10 minutes and start it"),
        QuickAction(symbol: "cup.and.saucer.fill", title: "Coffee", detail: "Find a place\nnear me", command: "Open Maps and search for coffee near me"),
        QuickAction(symbol: "cloud.sun.fill", title: "Weather", detail: "Tell me how\nit is today", command: "Open Weather and tell me the weather today"),
        QuickAction(symbol: "note.text", title: "Note", detail: "Start an\nempty note", command: "Open Notes and make a new note"),
    ]
}

private struct QuickActions: View {
    let run: (String) -> Void

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 14) {
                ForEach(Array(QuickAction.all.enumerated()), id: \.element.id) { index, action in
                    Button { run(action.command) } label: { QuickCard(action: action, isDark: index % 3 == 0) }
                        .buttonStyle(PressStyle())
                        .accessibilityLabel("\(action.title). \(action.detail.replacingOccurrences(of: "\n", with: " "))")
                        .scrollTransition(.interactive, axis: .horizontal) { content, phase in
                            content
                                .scaleEffect(phase.isIdentity ? 1 : 0.92)
                                .opacity(phase.isIdentity ? 1 : 0.7)
                        }
                }
            }
            .scrollTargetLayout()
            .padding(.vertical, 14)
        }
        .contentMargins(.horizontal, 18, for: .scrollContent)
        .scrollTargetBehavior(.viewAligned)
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
        .padding(.vertical, -14)
    }
}

private struct QuickCard: View {
    let action: QuickAction
    let isDark: Bool

    var body: some View {
        if isDark {
            DarkCard(radius: 30) { inside }
        } else {
            inside.paperCard(radius: 30, fill: Theme.mist)
        }
    }

    private var inside: some View {
        VStack(alignment: .leading, spacing: 0) {
            IconDisc(symbol: action.symbol, size: 48, fill: isDark ? .white : Theme.paper, tint: isDark ? Theme.coal : Theme.ink)
            Spacer(minLength: 16)
            Text(action.title)
                .font(.yq(17, .bold, relativeTo: .headline))
                .foregroundStyle(isDark ? .white : Theme.ink)
            HStack(alignment: .bottom) {
                Text(action.detail)
                    .font(.yq(13, .medium, relativeTo: .footnote))
                    .foregroundStyle(isDark ? .white.opacity(0.74) : Theme.quiet)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(isDark ? Theme.coal : Theme.onSolid)
                    .frame(width: 34, height: 34)
                    .background(isDark ? .white : Theme.solid, in: .circle)
            }
            .padding(.top, 6)
        }
        .padding(18)
        .frame(width: 174, height: 196, alignment: .topLeading)
    }
}

// MARK: - Recent commands

private struct RecentCommands: View {
    @ObservedObject var history: History
    let showAll: () -> Void
    let reuse: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionTitle(title: "Recent", action: history.entries.isEmpty ? nil : ("View all", showAll))
            if history.entries.isEmpty {
                HStack(spacing: 14) {
                    IconDisc(symbol: "waveform", size: 44, fill: Theme.mist, tint: Theme.ink)
                    Text("Tap the round button and say “Open Calculator”.")
                        .font(.yq(14, .medium))
                        .foregroundStyle(Theme.quiet)
                    Spacer(minLength: 0)
                }
                .padding(16)
                .paperCard()
            } else {
                VStack(spacing: 12) {
                    ForEach(history.entries.prefix(3)) { entry in
                        Button { reuse(entry.text) } label: { row(entry) }
                            .buttonStyle(PressStyle())
                            .accessibilityHint("Puts it in the field to use again")
                            .transition(.asymmetric(insertion: .move(edge: .top).combined(with: .opacity), removal: .opacity))
                    }
                }
            }
        }
        .animation(.smooth(duration: 0.4), value: history.entries)
    }

    private func row(_ entry: History.Entry) -> some View {
        HStack(spacing: 14) {
            CheckBox(symbol: entry.state == .stopped ? nil : entry.symbol, fill: entry.state == .failed ? Theme.danger : Theme.solid)
            VStack(alignment: .leading, spacing: 4) {
                Text(entry.text)
                    .font(.yq(14, .semibold))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(2)
                Text(entry.summary)
                    .font(.yq(12, .medium, relativeTo: .caption))
                    .foregroundStyle(Theme.quiet)
                    .lineLimit(1)
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 8)
            Image(systemName: "arrow.up.left")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(Theme.quiet)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .paperCard()
        .contentShape(.rect)
    }
}
