// Added for YQcontrol (2026).

import SonioxSpeech
import SwiftUI

/// Which AI acts, and what turns the voice into words.
struct VoiceView: View {
    @EnvironmentObject private var session: SessionController
    @AppStorage(MicCapture.clearVoiceKey) private var clearVoice = true
    @AppStorage(Speaker.key) private var speaksAnswers = true
    @AppStorage(VoiceVolume.key) private var voiceVolume = 1.0
    @AppStorage(Patience.key) private var patience = Patience.normal
    @State private var showingActions = false

    private var isAutomatic: Bool { session.actionChoice == .automatic }

    private var modelName: String {
        switch session.actionChoice {
        case .automatic: "Automatic"
        case .model(let id): session.actionCatalog.model(id).name
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                PageTitle(kicker: "How it thinks and hears", title: "Voice & AI") {
                    IconDisc(symbol: "sparkles", size: 50, fill: Theme.card, tint: .white)
                }
                .arrives(0)

                if !session.canConfigure {
                    Label("Stop YQcontrol to change these.", systemImage: "lock.fill")
                        .font(.yq(13, .semibold, relativeTo: .footnote))
                        .foregroundStyle(Theme.ink)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .paperCard(radius: 16, fill: Theme.mist)
                }

                Group {
                    brain.arrives(1)
                    AICheckCard().arrives(1)
                    SettingGroup(title: "Language") { LanguageChoices(showsDefault: true) }.arrives(2)
                    SettingGroup(title: "When you pause", note: "How long it waits in silence before it takes your sentence as finished. “Stop” always counts at once.") {
                        Segments(options: Patience.allCases, title: \.title, chosen: $patience)
                    }
                    .arrives(2)
                    ears.arrives(3)
                    SettingGroup(title: "Sound", note: "Turn Clear voice off if YQcontrol hears you worse with it.") {
                        SettingRow(symbol: "person.wave.2.fill", title: "Clear voice", detail: "Removes noise and the phone’s own sound") {
                            Toggle("Clear voice", isOn: $clearVoice).labelsHidden().tint(Theme.toggle)
                                .accessibilityIdentifier("clear-voice")
                        }
                        RowDivider()
                        SettingRow(symbol: "speaker.wave.2.fill", title: "Speak answers", detail: "Reads out its questions and answers") {
                            Toggle("Speak answers", isOn: $speaksAnswers).labelsHidden().tint(Theme.toggle)
                        }
                        RowDivider()
                        SettingRow(symbol: "speaker.plus.fill", title: "Voice volume", detail: "Or press the volume buttons while it speaks") {
                            Text("\(Int((voiceVolume * 100).rounded()))%")
                                .font(.yq(14, .semibold))
                                .monospacedDigit()
                                .foregroundStyle(Theme.quiet)
                        }
                        Slider(value: $voiceVolume, in: VoiceVolume.range)
                            .tint(Theme.toggle)
                            .padding(.horizontal, 18)
                            .padding(.bottom, 16)
                            .accessibilityLabel("Voice volume")
                    }
                    .arrives(4)
                }
                .disabled(!session.canConfigure)
                .opacity(session.canConfigure ? 1 : 0.55)
            }
            .animation(.smooth, value: session.canConfigure)
            .padding(.horizontal, 18)
            .padding(.bottom, BottomBar.height + 12)
        }
        .scrollIndicators(.hidden)
        .sheet(isPresented: $showingActions) { ActionModelPicker(catalog: session.actionCatalog) }
        .onChange(of: session.canConfigure) { _, idle in
            if !idle { showingActions = false }
        }
    }

    private var brain: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionTitle(title: "Brain")
            Button { showingActions = true } label: {
                DarkCard(isCalm: true) {
                    VStack(alignment: .leading, spacing: 0) {
                        HStack {
                            IconDisc(symbol: isAutomatic ? "bolt.fill" : "brain", size: 48)
                            Spacer()
                            if isAutomatic {
                                Text("Fastest")
                                    .font(.yq(12, .semibold, relativeTo: .caption))
                                    .foregroundStyle(Theme.coal)
                                    .padding(.horizontal, 13)
                                    .padding(.vertical, 7)
                                    .background(Theme.tint(for: .done), in: .capsule)
                            }
                        }
                        Text(modelName)
                            .font(.yq(21, .bold, relativeTo: .title2))
                            .padding(.top, 20)
                        HStack(alignment: .bottom) {
                            Text(isAutomatic ? "A quick AI first. If it is slow or stuck, a smarter one joins in." : "Your own choice. Automatic is usually the fastest.")
                                .font(.yq(13, .medium, relativeTo: .footnote))
                                .foregroundStyle(.white.opacity(0.76))
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 12)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(Theme.coal)
                                .frame(width: 38, height: 38)
                                .background(.white, in: .circle)
                        }
                        .padding(.top, 6)
                    }
                    .padding(20)
                }
            }
            .buttonStyle(PressStyle(scale: 0.98))
            .accessibilityIdentifier("action-model")

            if !isAutomatic {
                Button("Use Automatic, the fastest") {
                    withAnimation(.smooth) { session.actionChoice = .automatic }
                }
                .buttonStyle(SolidButtonStyle(fill: Theme.mist, text: Theme.ink))
                .transition(.opacity.combined(with: .offset(y: -8)))
            }
        }
        .animation(.smooth, value: isAutomatic)
    }

    private var ears: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionTitle(title: "Ears")
            VStack(spacing: 0) {
                choice(.automatic, "wand.and.stars", "Soniox with its key. Otherwise OpenRouter for two languages, Apple for one")
                RowDivider()
                choice(.apple, "iphone", "Free. On this iPhone when it can. One language")
                RowDivider()
                choice(.soniox, "bolt.horizontal.fill", "Live words. Needs a Soniox key")
            }
            .paperCard()

            Text("With your OpenRouter key")
                .font(.yq(13, .semibold, relativeTo: .footnote))
                .foregroundStyle(Theme.quiet)
                .padding(.top, 4)
            VStack(spacing: 0) {
                ForEach(Array(OpenRouterSpeechRecognizer.Model.allCases.enumerated()), id: \.element) { index, model in
                    if index > 0 { RowDivider() }
                    choice(.openRouter(model), model.isLive ? "dot.radiowaves.left.and.right" : "text.bubble.fill",
                           model.isLive ? "Live words. Costs credit while on" : "Words after each pause")
                }
            }
            .paperCard()
        }
    }

    private func choice(_ choice: VoiceChoice, _ symbol: String, _ detail: String) -> some View {
        let isChosen = session.voiceChoice == choice
        return Button {
            withAnimation(.smooth(duration: 0.3)) { session.voiceChoice = choice }
        } label: {
            SettingRow(symbol: symbol, title: choice.title, detail: detail) {
                ChoiceMark(isChosen: isChosen)
            }
        }
        .buttonStyle(PressStyle(scale: 0.98))
        .accessibilityAddTraits(isChosen ? .isSelected : [])
        .accessibilityIdentifier("voice-\(choice.rawValue)")
        .sensoryFeedback(.selection, trigger: isChosen)
    }
}

/// The languages to speak, with what each choice means.
struct LanguageChoices: View {
    /// Whether English is marked before anything was chosen.
    var showsDefault = false
    @AppStorage(SpokenLanguage.key) private var chosen = ""

    private let rows: [(language: SpokenLanguage, symbol: String, detail: String)] = [
        (.both, "globe", "Mixed too. Your voice goes to OpenRouter, which costs a little credit"),
        (.english, "character.bubble.fill", "Free, by Apple. On this iPhone when it can"),
        (.arabic, "character.bubble.fill.ar", "Free, by Apple. On this iPhone when it can"),
    ]

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.element.language) { index, row in
                if index > 0 { RowDivider() }
                let isChosen = chosen == row.language.rawValue || (showsDefault && chosen.isEmpty && row.language == .english)
                Button {
                    withAnimation(.smooth(duration: 0.3)) { chosen = row.language.rawValue }
                } label: {
                    SettingRow(symbol: row.symbol, title: row.language.title, detail: row.detail) { ChoiceMark(isChosen: isChosen) }
                }
                .buttonStyle(PressStyle(scale: 0.98))
                .accessibilityAddTraits(isChosen ? .isSelected : [])
                .accessibilityIdentifier("language-\(row.language.rawValue)")
            }
        }
        .sensoryFeedback(.selection, trigger: chosen)
    }
}
