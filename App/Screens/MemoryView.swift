// Added for YQcontrol (2026).

import AgentLoop
import SwiftUI

/// What it learned: the ways that worked, how often, and how sure it is of them.
struct MemoryView: View {
    @EnvironmentObject private var session: SessionController
    @AppStorage(SessionController.learnsKey) private var learns = true
    @State private var recipes: [ExperienceStore.Recipe] = []
    @State private var games: [ExperienceStore.Game] = []
    @State private var confirming = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                SettingGroup(title: "Learning", note: "After each task it notes which steps worked and which did nothing. A similar task later starts with that. It keeps notes; it doesn’t change the AI itself. What you typed is never kept, and the notes stay on this iPhone until a similar task needs them: then the AI gets that note.") {
                    SettingRow(symbol: "graduationcap.fill", title: "Learn from my tasks") {
                        Toggle("Learn from my tasks", isOn: $learns).labelsHidden().tint(Theme.toggle)
                            .accessibilityIdentifier("learns")
                    }
                }
                .arrives(0)

                if recipes.isEmpty, games.isEmpty {
                    Text("Nothing learned yet. Do something with two steps or more, such as “open Photos and show my last photo”.")
                        .font(.yq(14, .medium))
                        .foregroundStyle(Theme.quiet)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(18)
                        .paperCard()
                        .arrives(1)
                } else {
                    let count = recipes.count + games.count
                    SectionTitle(title: "\(count) \(count == 1 ? "skill" : "skills")", action: ("Forget all", { confirming = true }))
                    ForEach(games) { game in card(game) }
                    ForEach(recipes) { recipe in card(recipe) }
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 10)
            .padding(.bottom, BottomBar.height + 12)
            .animation(.smooth, value: recipes)
            .animation(.smooth, value: games)
        }
        .scrollIndicators(.hidden)
        .background { LivingBackground() }
        .navigationTitle("What it learned")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Forget everything it learned?", isPresented: $confirming, titleVisibility: .visible) {
            Button("Forget all", role: .destructive) {
                Task { await session.memory.forgetEverything(); await load() }
            }
        }
        .task { await load() }
    }

    private func load() async {
        #if DEBUG
        if UserDefaults.standard.string(forKey: "examples") != nil {
            (recipes, games) = (Self.samples, Self.sampleGames)
            return
        }
        #endif
        recipes = await session.memory.recipes
        games = await session.memory.games
    }

    private func card(_ game: ExperienceStore.Game) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                Label(game.name, systemImage: "gamecontroller.fill").font(.yq(15, .bold)).foregroundStyle(Theme.ink)
                Spacer(minLength: 12)
                forget(game.id)
            }
            ForEach(game.facts, id: \.self) { fact in
                Text("•  \(fact)")
                    .font(.yq(12, .medium, relativeTo: .caption))
                    .foregroundStyle(Theme.quiet)
                    .fixedSize(horizontal: false, vertical: true)
            }
            let places = (game.places ?? []).map(\.control.name).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
            if !places.isEmpty {
                Label("Knows where to press: " + places.joined(separator: ", "), systemImage: "hand.tap.fill")
                    .font(.yq(12, .semibold, relativeTo: .caption))
                    .foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .paperCard()
    }

    private func forget(_ id: UUID) -> some View {
        Menu {
            Button("Forget this", role: .destructive) {
                Task { await session.memory.forget(id); await load() }
            }
        } label: {
            Image(systemName: "ellipsis").foregroundStyle(Theme.quiet).frame(width: 32, height: 28)
        }
        .accessibilityLabel("More")
    }

    private func card(_ recipe: ExperienceStore.Recipe) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                Text(recipe.task).font(.yq(15, .bold)).foregroundStyle(Theme.ink)
                Spacer(minLength: 12)
                forget(recipe.id)
            }
            Text(recipe.steps.joined(separator: "  ›  "))
                .font(.yq(12, .medium, relativeTo: .caption))
                .foregroundStyle(Theme.quiet)
            HStack(spacing: 10) {
                ProgressView(value: recipe.confidence).tint(Theme.toggle).accessibilityLabel("How sure it is")
                Text("Worked \(recipe.successes)×" + (recipe.failures > 0 ? " · failed \(recipe.failures)×" : ""))
                    .font(.yq(12, .semibold, relativeTo: .caption))
                    .foregroundStyle(Theme.ink)
                    .fixedSize()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .paperCard()
    }

    #if DEBUG
    private static let sampleGames: [ExperienceStore.Game] = [
        .init(name: "Obby Tower", app: "com.roblox.robloxmobile", facts: ["The red bricks kill, the green ones save your place", "Jump at the edge while walking, not before"], lastPlayed: .now,
              places: ["joystick", "jump"].map { .init(control: .init(name: $0, x: 90, y: 780), width: 440, height: 956) }),
    ]
    private static let samples: [ExperienceStore.Recipe] = [
        .init(task: "Turn on dark mode", steps: ["open \"Settings\"", "tap \"Display & Brightness\"", "tap \"Dark\""], app: "com.apple.Preferences", successes: 4, failures: 0, lastUsed: .now),
        .init(task: "Open my last photo", steps: ["open \"Photos\"", "tap \"Library\"", "tap \"Photo\""], app: "com.apple.mobileslideshow", successes: 2, failures: 1, lastUsed: .now),
    ]
    #endif
}
