// Modified for YQcontrol (2026): the new design; all of Stardive's settings are still here.

import SwiftUI

struct SettingsView: View {
    @ObservedObject var history: History
    @EnvironmentObject private var session: SessionController
    @AppStorage(SessionController.turnsOffHelperKey) private var turnsOffHelper = true
    @AppStorage(History.keepsKey) private var keepsHistory = true
    @AppStorage(Appearance.key) private var appearance = Appearance.light
    @State private var showingCountdownWarning = false
    @State private var confirmingClear = false
    @State private var saved: [KeyProvider: Bool] = [:]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    PageTitle(kicker: "Make it yours", title: "Settings") {
                        IconDisc(symbol: "slider.horizontal.3", size: 50, fill: Theme.card, tint: .white)
                    }
                    .arrives(0)
                    keys.arrives(1)
                    helper.arrives(2)
                    safety.arrives(3)
                    look.arrives(4)
                    activity.arrives(5)
                    more.arrives(6)
                    about.arrives(7)
                }
                .padding(.horizontal, 18)
                .padding(.bottom, BottomBar.height + 12)
            }
            .scrollIndicators(.hidden)
            .background { LivingBackground() }
            .toolbar(.hidden, for: .navigationBar)
            .onAppear(perform: readKeys)
        }
    }

    private func readKeys() {
        for provider in KeyProvider.allCases { saved[provider] = SecretStore.get(provider.account) != nil }
    }

    // MARK: Groups

    private var keys: some View {
        SettingGroup(title: "API keys", note: "Keys stay in this iPhone’s Keychain.") {
            ForEach(Array(KeyProvider.allCases.enumerated()), id: \.element) { index, provider in
                if index > 0 { RowDivider() }
                NavigationLink {
                    KeyEditor(provider: provider, saved: Binding(get: { saved[provider] ?? false }, set: { saved[provider] = $0 }))
                        .disabled(!session.canConfigure)
                } label: {
                    SettingRow(symbol: provider == .openRouter ? "key.fill" : "waveform", title: provider.rawValue,
                               detail: provider == .openRouter ? "Runs the AI. Needed" : "Live words. Optional") {
                        HStack(spacing: 10) {
                            Text(saved[provider] == true ? "Saved" : "Add")
                                .font(.yq(12, .semibold, relativeTo: .caption))
                                .foregroundStyle(saved[provider] == true ? Theme.quiet : Theme.onSolid)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(saved[provider] == true ? Theme.mist : Theme.solid, in: .capsule)
                            Chevron()
                        }
                    }
                }
                .buttonStyle(PressStyle(scale: 0.98))
                .accessibilityIdentifier("provider-\(provider.account.rawValue)")
            }
        }
    }

    private var helper: some View {
        SettingGroup(title: "iCTRL", note: "While iCTRL is on, iOS shows “Automation Running”. That message is Apple’s and goes away with iCTRL.") {
            SettingRow(symbol: "power", title: session.helperIsRunning ? "iCTRL is on" : "iCTRL is off",
                       detail: session.helperIsRunning ? nil : "It opens by itself when you start") {
                if session.helperIsRunning {
                    Button("Turn off") { Task { await session.turnOffHelper() } }
                        .buttonStyle(SolidButtonStyle())
                }
            }
            RowDivider()
            SettingRow(symbol: "moon.fill", title: "Turn off when I stop", detail: "Stop ends iCTRL too") {
                Toggle("Turn off iCTRL when I stop", isOn: $turnsOffHelper).labelsHidden().tint(Theme.toggle)
                    .accessibilityIdentifier("turns-off-helper")
            }
        }
        .animation(.smooth, value: session.helperIsRunning)
    }

    private var safety: some View {
        SettingGroup(title: "Safety", note: session.skipActionCountdowns
                     ? "Actions run at once. Turn this off to get the time to cancel back."
                     : "YQcontrol gives you three seconds to cancel an action it finds risky.") {
            SettingRow(symbol: "shield.lefthalf.filled", title: "Skip countdowns", detail: "Before sending, paying or deleting") {
                Toggle("Skip action countdowns", isOn: Binding(
                    get: { session.skipActionCountdowns },
                    set: { skip in
                        if skip { showingCountdownWarning = true } else { session.skipActionCountdowns = false }
                    }
                ))
                .labelsHidden()
                .tint(Theme.toggle)
                .disabled(!session.canConfigure)
                .accessibilityIdentifier("skip-action-countdowns")
            }
        }
        .alert("Skip action countdowns?", isPresented: $showingCountdownWarning) {
            Button("Cancel", role: .cancel) {}
            Button("Skip Countdowns", role: .destructive) { session.skipActionCountdowns = true }
        } message: {
            Text("YQcontrol can send messages, post, make payments, or delete items immediately, even if it misunderstands you. You won’t have time to cancel. This stays on until you turn it off.")
        }
    }

    private var look: some View {
        SettingGroup(title: "Look") {
            HStack(spacing: 8) {
                ForEach(Appearance.allCases, id: \.self) { option in
                    let isChosen = appearance == option
                    Button {
                        withAnimation(.smooth(duration: 0.35)) { appearance = option }
                    } label: {
                        Text(option.title)
                            .font(.yq(13, .semibold, relativeTo: .footnote))
                            .foregroundStyle(isChosen ? Theme.onSolid : Theme.quiet)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(isChosen ? Theme.solid : Theme.mist, in: .rect(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(PressStyle())
                    .accessibilityAddTraits(isChosen ? .isSelected : [])
                }
            }
            .padding(12)
        }
        .sensoryFeedback(.selection, trigger: appearance)
    }

    private var activity: some View {
        SettingGroup(title: "Activity", note: "The list of what you asked for, for seven days. It never leaves this iPhone.") {
            SettingRow(symbol: "clock.fill", title: "Keep my activity") {
                Toggle("Keep my activity", isOn: $keepsHistory).labelsHidden().tint(Theme.toggle)
                    .onChange(of: keepsHistory) { history.save() }
            }
            RowDivider()
            Button { confirmingClear = true } label: {
                SettingRow(symbol: "trash.fill", title: "Clear activity") { Chevron() }
            }
            .buttonStyle(PressStyle(scale: 0.98))
            .disabled(history.entries.isEmpty)
            .opacity(history.entries.isEmpty ? 0.5 : 1)
            .confirmationDialog("Clear all activity?", isPresented: $confirmingClear, titleVisibility: .visible) {
                Button("Clear", role: .destructive) { history.clear() }
            }
        }
    }

    private var more: some View {
        SettingGroup(title: "More") {
            NavigationLink { ShortcutGuide() } label: {
                SettingRow(symbol: "square.2.layers.3d.fill", title: "Make the shortcut", detail: "Start with Siri or the Action button") { Chevron() }
            }
            .buttonStyle(PressStyle(scale: 0.98))
            RowDivider()
            NavigationLink { RecentTapsView() } label: {
                SettingRow(symbol: "hand.tap.fill", title: "Recent taps", detail: "Where it tapped, to find mistakes") { Chevron() }
            }
            .buttonStyle(PressStyle(scale: 0.98))
            .accessibilityIdentifier("recent-taps")
        }
    }

    private var about: some View {
        VStack(spacing: 10) {
            BrandMark(size: 54, isLit: true)
                .padding(13)
                .background(Theme.card, in: .rect(cornerRadius: 20, style: .continuous))
            Text("YQcontrol \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")")
                .font(.yq(14, .bold))
                .foregroundStyle(Theme.ink)
            Text("Based on Stardive by Daniel Ou, with iCTRL by OpenMinis (Apache 2.0). Set in Montserrat (OFL).")
                .font(.yq(11, .medium, relativeTo: .caption2))
                .foregroundStyle(Theme.quiet)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 6)
    }
}

/// The steps of the shortcut that starts iCTRL and YQcontrol together.
struct ShortcutGuide: View {
    @Environment(\.openURL) private var openURL
    @State private var copied = false

    private let steps: [(symbol: String, title: String, detail: String)] = [
        ("questionmark.circle.fill", "Is the Helper Running", "Add this YQcontrol action first"),
        ("arrow.triangle.branch", "If", "Set it to: result is false"),
        ("link", "Open URLs", "ictrl://start"),
        ("arrow.down.to.line", "End If", "It comes with If. Leave it here"),
        ("waveform", "Start YQcontrol", "Or Type to YQcontrol, to write instead"),
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                DarkCard(isCalm: true) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Start it from anywhere")
                            .font(.yq(21, .bold, relativeTo: .title2))
                        Text("Make a new shortcut named Pilot with these steps, in this order. Then say “Siri, Pilot” or set it as your Action button.")
                            .font(.yq(13, .medium, relativeTo: .footnote))
                            .foregroundStyle(.white.opacity(0.78))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(20)
                }
                .arrives(0)

                VStack(spacing: 0) {
                    ForEach(Array(steps.enumerated()), id: \.element.title) { index, step in
                        if index > 0 { RowDivider() }
                        SettingRow(symbol: step.symbol, title: "\(index + 1). \(step.title)", detail: step.detail) {
                            if step.symbol == "link" {
                                Button(copied ? "Copied" : "Copy") {
                                    UIPasteboard.general.string = "ictrl://start"
                                    withAnimation(.smooth) { copied = true }
                                }
                                .buttonStyle(SolidButtonStyle(fill: Theme.mist, text: Theme.ink))
                            }
                        }
                    }
                }
                .paperCard()
                .arrives(1)

                Button("Open Shortcuts") { openURL(URL(string: "shortcuts://create-shortcut")!) }
                    .buttonStyle(SolidButtonStyle())
                    .arrives(2)
            }
            .padding(.horizontal, 18)
            .padding(.top, 10)
            .padding(.bottom, BottomBar.height + 12)
        }
        .scrollIndicators(.hidden)
        .background { LivingBackground() }
        .navigationTitle("Shortcut")
        .navigationBarTitleDisplayMode(.inline)
        .sensoryFeedback(.success, trigger: copied) { _, new in new }
    }
}
