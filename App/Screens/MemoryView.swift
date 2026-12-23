// Added for YQcontrol (2026).

import AgentLoop
import SwiftUI

/// What it learned: the ways that worked, how often, and how sure it is of them.
struct MemoryView: View {
    @EnvironmentObject private var session: SessionController
    @AppStorage(SessionController.learnsKey) private var learns = true
    @State private var recipes: [ExperienceStore.Recipe] = []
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

                if recipes.isEmpty {
                    Text("Nothing learned yet. Do something with two steps or more, such as “open Photos and show my last photo”.")
                        .font(.yq(14, .medium))
                        .foregroundStyle(Theme.quiet)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(18)
                        .paperCard()
                        .arrives(1)
                } else {
                    SectionTitle(title: "\(recipes.count) \(recipes.count == 1 ? "skill" : "skills")", action: ("Forget all", { confirming = true }))
                    ForEach(recipes) { recipe in card(recipe) }
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 10)
            .padding(.bottom, BottomBar.height + 12)
            .animation(.smooth, value: recipes)
        }
        .scrollIndicators(.hidden)
        .background { LivingBackground() }
        .navigationTitle("What it learned")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Forget everything it learned?", isPresented: $confirming, titleVisibility: .visible) {
            Button("Forget all", role: .destructive) {
                Task { await session.memory.forgetEverything(); recipes = [] }
            }
        }
        .task { recipes = await load() }
    }

    private func load() async -> [ExperienceStore.Recipe] {
        #if DEBUG
        if UserDefaults.standard.string(forKey: "examples") != nil { return Self.samples }
        #endif
        return await session.memory.recipes
    }

    private func card(_ recipe: ExperienceStore.Recipe) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                Text(recipe.task).font(.yq(15, .bold)).foregroundStyle(Theme.ink)
                Spacer(minLength: 12)
                Menu {
                    Button("Forget this", role: .destructive) {
                        Task { await session.memory.forget(recipe.id); recipes = await load() }
                    }
                } label: {
                    Image(systemName: "ellipsis").foregroundStyle(Theme.quiet).frame(width: 32, height: 28)
                }
                .accessibilityLabel("More")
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
    private static let samples: [ExperienceStore.Recipe] = [
        .init(task: "Turn on dark mode", steps: ["open \"Settings\"", "tap \"Display & Brightness\"", "tap \"Dark\""], app: "com.apple.Preferences", successes: 4, failures: 0, lastUsed: .now),
        .init(task: "Open my last photo", steps: ["open \"Photos\"", "tap \"Library\"", "tap \"Photo\""], app: "com.apple.mobileslideshow", successes: 2, failures: 1, lastUsed: .now),
    ]
    #endif
}
