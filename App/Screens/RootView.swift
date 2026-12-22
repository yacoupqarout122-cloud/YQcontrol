// Added for YQcontrol (2026).

import SwiftUI

enum Page: Int, CaseIterable, Hashable {
    case home, activity, voice, settings

    var symbol: String {
        switch self {
        case .home: "house.fill"
        case .activity: "list.bullet.rectangle.portrait.fill"
        case .voice: "waveform.circle.fill"
        case .settings: "gearshape.fill"
        }
    }

    var title: String {
        switch self {
        case .home: "Home"
        case .activity: "Activity"
        case .voice: "Voice and AI"
        case .settings: "Settings"
        }
    }
}

struct RootView: View {
    @EnvironmentObject private var session: SessionController
    @Environment(\.scenePhase) private var scenePhase
    @State private var page = Page.home
    @State private var keyboardIsUp = false

    init(page: Page = .home) { _page = State(initialValue: page) }

    var body: some View {
        ZStack(alignment: .bottom) {
            LivingBackground()

            Group {
                switch page {
                case .home: HomeView(show: { show($0) })
                case .activity: ActivityView(history: session.history)
                case .voice: VoiceView()
                case .settings: SettingsView(history: session.history)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: 16)), removal: .opacity))

            if !keyboardIsUp {
                BottomBar(page: $page)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .overlay(alignment: .top) { ProblemBanner().padding(.horizontal, 14).padding(.top, 6) }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
            withAnimation(.smooth(duration: 0.3)) { keyboardIsUp = true }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            withAnimation(.smooth(duration: 0.3)) { keyboardIsUp = false }
        }
        .onChange(of: session.isStarting) { _, starting in
            if starting { show(.home) }
        }
        .task(id: "\(scenePhase) \(session.isRunning)") {
            if scenePhase == .active { await session.refreshHelper() }
        }
        .onChange(of: session.actionChoice) { session.settingsDidChange() }
        .onChange(of: session.voiceChoice) { session.settingsDidChange() }
        .tint(Theme.ink)
    }

    private func show(_ page: Page) {
        withAnimation(.smooth(duration: 0.38)) { self.page = page }
    }
}

/// The bar with the four pages and the Talk button in its middle.
struct BottomBar: View {
    @Binding var page: Page
    @Namespace private var space

    /// The room pages leave free at their end.
    static let height: CGFloat = 112

    var body: some View {
        HStack(spacing: 0) {
            item(.home)
            item(.activity)
            TalkButton()
                .frame(width: 96)
                .offset(y: -12)
            item(.voice)
            item(.settings)
        }
        .padding(.horizontal, 12)
        .padding(.top, 10)
        .background {
            UnevenRoundedRectangle(topLeadingRadius: 34, topTrailingRadius: 34, style: .continuous)
                .fill(Theme.paper)
                .shadow(color: Color(red: 0.2, green: 0.27, blue: 0.42).opacity(0.13), radius: 22, y: -6)
                .ignoresSafeArea(edges: .bottom)
        }
    }

    private func item(_ item: Page) -> some View {
        Button {
            withAnimation(.smooth(duration: 0.38)) { page = item }
        } label: {
            VStack(spacing: 7) {
                Image(systemName: item.symbol)
                    .font(.system(size: 21, weight: .semibold))
                    .foregroundStyle(page == item ? Theme.ink : Theme.faint)
                    .symbolEffect(.bounce, options: .speed(1.4), value: page == item)
                ZStack {
                    if page == item {
                        Circle().fill(Theme.ink).matchedGeometryEffect(id: "dot", in: space)
                    }
                }
                .frame(width: 6, height: 6)
            }
            .frame(maxWidth: .infinity, minHeight: 50)
            .contentShape(.rect)
        }
        .buttonStyle(PressStyle(scale: 0.88))
        .accessibilityLabel(item.title)
        .accessibilityAddTraits(page == item ? .isSelected : [])
        .accessibilityIdentifier("page-\(item)")
    }
}

/// Starts and stops a session. While one runs, its rings follow the voice.
struct TalkButton: View {
    @EnvironmentObject private var session: SessionController

    private var isBusy: Bool { session.isStarting || session.isStopping }
    private var isOn: Bool { session.isRunning || session.isStarting }

    var body: some View {
        Button {
            Task {
                if isOn { await session.stop() } else { await session.begin() }
            }
        } label: {
            ZStack {
                if session.isRunning { VoiceRings(loudness: session.loudness).transition(.opacity) }
                Circle().fill(Theme.card)
                Circle().strokeBorder(Theme.ring, lineWidth: 4)
                if isBusy { Spinner().transition(.opacity) }
                if isOn {
                    StopMark(size: 21).transition(.scale(scale: 0.4).combined(with: .opacity))
                } else {
                    Image(systemName: "waveform")
                        .font(.system(size: 25, weight: .bold))
                        .foregroundStyle(.white)
                        .transition(.scale(scale: 0.6).combined(with: .opacity))
                }
            }
            .frame(width: 68, height: 68)
            .shadow(color: .black.opacity(0.22), radius: 14, y: 8)
            .animation(.smooth(duration: 0.35), value: isOn)
            .animation(.smooth(duration: 0.35), value: isBusy)
        }
        .buttonStyle(PressStyle(scale: 0.92))
        .disabled(session.isStopping)
        .accessibilityLabel(session.isStarting ? "Cancel" : session.isStopping ? "Stopping" : session.isRunning ? "Stop" : "Talk")
        .accessibilityIdentifier("talk-button")
    }
}

private struct VoiceRings: View {
    @ObservedObject var loudness: Loudness

    var body: some View {
        let level = CGFloat(loudness.level)
        ZStack {
            Circle().fill(Theme.ring.opacity(0.22)).scaleEffect(1.18 + level * 0.62)
            Circle().fill(Theme.ring.opacity(0.32)).scaleEffect(1.08 + level * 0.32)
        }
        .animation(.smooth(duration: 0.22), value: loudness.level)
    }
}

private struct Spinner: View {
    @State private var turns = false

    var body: some View {
        Circle()
            .trim(from: 0, to: 0.26)
            .stroke(.white, style: StrokeStyle(lineWidth: 4, lineCap: .round))
            .padding(2)
            .rotationEffect(.degrees(turns ? 360 : 0))
            .animation(.linear(duration: 0.9).repeatForever(autoreverses: false), value: turns)
            .onAppear { turns = true }
    }
}

/// What went wrong, sliding in from the top until it is closed.
private struct ProblemBanner: View {
    @EnvironmentObject private var session: SessionController

    var body: some View {
        ZStack {
            if !session.problem.isEmpty {
                HStack(alignment: .center, spacing: 12) {
                    IconDisc(symbol: "exclamationmark", size: 36, fill: Theme.tint(for: .error))
                    Text(session.problem)
                        .font(.yq(13, .medium, relativeTo: .footnote))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button { session.dismissProblem() } label: {
                        CrossMark(size: 11)
                            .frame(width: 36, height: 36)
                            .background(.white.opacity(0.16), in: .circle)
                            .frame(width: 44, height: 44)
                            .contentShape(.rect)
                    }
                    .buttonStyle(PressStyle())
                    .accessibilityLabel("Close")
                }
                .padding(14)
                .background(Theme.card, in: .rect(cornerRadius: 24, style: .continuous))
                .shadow(color: .black.opacity(0.28), radius: 20, y: 10)
                .transition(.move(edge: .top).combined(with: .opacity))
                .accessibilityIdentifier("problem")
            }
        }
        .animation(.spring(duration: 0.45, bounce: 0.2), value: session.problem)
        .sensoryFeedback(.error, trigger: session.problem) { _, new in !new.isEmpty }
    }
}
