// Added for YQcontrol (2026).

import Foundation
import StardiveProtocol

/// What the loop remembers from one task to the next.
public protocol AgentMemory: Sendable {
    /// Short lines for the AI about this kind of task and this app; empty when nothing is known.
    func recall(_ instruction: String, app: String) async -> [String]
    /// Takes in a task that has ended.
    func learn(_ task: FinishedTask) async
    /// What is known about a game, by its name and the app it runs in.
    func gameNotes(_ name: String, app: String) async -> [String]
    /// Keeps a fact about a game.
    func keep(_ fact: String, about name: String, app: String) async
    /// Where the fixed controls of a game are on a screen of this size.
    func gameControls(_ name: String, app: String, width: Double, height: Double) async -> [GameControl]
    /// Keeps where a control is.
    func keep(_ control: GameControl, width: Double, height: Double, about name: String, app: String) async
}

public extension AgentMemory {
    func gameControls(_ name: String, app: String, width: Double, height: Double) async -> [GameControl] { [] }
    func keep(_ control: GameControl, width: Double, height: Double, about name: String, app: String) async {}
}

/// A task that has ended, as far as memory is concerned.
public struct FinishedTask: Sendable, Equatable {
    public struct Step: Sendable, Equatable {
        /// The bundle id of the app the step was done in.
        public var app: String
        /// The step in words, such as `tap "Library"`; nil when it means nothing on another day.
        public var words: String?
        /// Whether the step is known to have done nothing.
        public var didNothing: Bool

        public init(app: String, words: String?, didNothing: Bool = false) {
            self.app = app
            self.words = words
            self.didNothing = didNothing
        }
    }

    public var instruction: String
    public var steps: [Step]
    /// Nil when the task was completed.
    public var failure: String?
    public var seconds: Double

    public init(instruction: String, steps: [Step], failure: String? = nil, seconds: Double = 0) {
        self.instruction = instruction
        self.steps = steps
        self.failure = failure
        self.seconds = seconds
    }
}

/// Remembers which steps completed a task and which taps led nowhere, on this phone only.
///
/// This doesn't train the AI. It keeps notes, and the AI is shown the ones that fit when a similar
/// task comes up again. What was typed is never kept, nor which keys were pressed.
public actor ExperienceStore: AgentMemory {
    /// A way of doing something, and how it has gone.
    public struct Recipe: Codable, Sendable, Equatable, Identifiable {
        public var id = UUID()
        public var task: String
        public var steps: [String]
        /// The app most of the steps were done in.
        public var app: String
        public var successes = 1
        public var failures = 0
        public var seconds = 0.0
        public var lastUsed: Date
        /// Why it failed the last time.
        public var problem = ""

        public init(task: String, steps: [String], app: String, successes: Int = 1, failures: Int = 0, seconds: Double = 0, lastUsed: Date) {
            self.task = task
            self.steps = steps
            self.app = app
            self.successes = successes
            self.failures = failures
            self.seconds = seconds
            self.lastUsed = lastUsed
        }

        /// How sure it is that this works, 0 to 1. One success alone doesn't say much.
        public var confidence: Double { Double(successes) / Double(successes + failures + 1) }
    }

    /// A tap that did nothing.
    public struct DeadEnd: Codable, Sendable, Equatable {
        public var app: String
        public var step: String
        public var times = 1
        public var lastSeen: Date
    }

    /// A game and what was found out about it.
    public struct Game: Codable, Sendable, Equatable, Identifiable {
        public var id = UUID()
        public var name: String
        public var app: String
        public var facts: [String]
        public var lastPlayed: Date
        /// Where its fixed controls are, for each shape of screen it was played on. Missing in older files.
        public var places: [Place]?

        public init(name: String, app: String, facts: [String], lastPlayed: Date, places: [Place]? = nil) {
            self.name = name
            self.app = app
            self.facts = facts
            self.lastPlayed = lastPlayed
            self.places = places
        }

        public struct Place: Codable, Sendable, Equatable {
            public var control: GameControl
            public var width: Double
            public var height: Double

            public init(control: GameControl, width: Double, height: Double) {
                self.control = control
                self.width = width
                self.height = height
            }
        }
    }

    private struct Saved: Codable {
        var recipes: [Recipe] = []
        var deadEnds: [DeadEnd] = []
        var games: [Game]? = []
    }

    private var saved = Saved()
    private let file: URL?
    private let now: @Sendable () -> Date
    /// The task learned last, which the next one may correct.
    private var latest: (instruction: String, recipe: UUID)?

    static let mostRecipes = 200, mostDeadEnds = 300

    public init(file: URL?, now: @escaping @Sendable () -> Date = { Date() }) {
        self.file = file
        self.now = now
        if let file, let data = try? Data(contentsOf: file), let known = try? JSONDecoder().decode(Saved.self, from: data) { saved = known }
    }

    public static var defaultFile: URL? {
        try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("experience.json")
    }

    /// Everything known, the latest first.
    public var recipes: [Recipe] { saved.recipes.sorted { $0.lastUsed > $1.lastUsed } }

    /// Every game with something known about it, the latest first.
    public var games: [Game] { (saved.games ?? []).sorted { $0.lastPlayed > $1.lastPlayed } }

    public func forget(_ id: UUID) {
        saved.recipes.removeAll { $0.id == id }
        saved.games?.removeAll { $0.id == id }
        save()
    }

    public func forgetEverything() {
        saved = Saved()
        latest = nil
        save()
    }

    // MARK: - Remembering

    public func recall(_ instruction: String, app: String) -> [String] {
        var lines: [String] = []
        let words = Self.keywords(instruction)
        let alike = saved.recipes.map { (recipe: $0, likeness: Self.likeness(words, Self.keywords($0.task))) }
            .filter { $0.likeness >= 0.6 }
            .max { ($0.likeness, $0.recipe.confidence) < ($1.likeness, $1.recipe.confidence) }?.recipe
        if let alike {
            if alike.successes > alike.failures {
                let often = alike.successes == 1 ? "" : " \(alike.successes) times"
                lines.append("This worked before\(often) for \"\(alike.task)\": \(alike.steps.joined(separator: ", "))")
            } else if !alike.problem.isEmpty {
                lines.append("\"\(alike.task)\" failed before: \(alike.problem). Try another way.")
            }
        }
        let known = saved.deadEnds.filter { $0.app == app && $0.times >= 2 && !app.isEmpty }.sorted { ($0.times, $0.lastSeen) > ($1.times, $1.lastSeen) }
        for deadEnd in known.prefix(3) { lines.append("In this app, \(deadEnd.step) did nothing before.") }
        return lines
    }

    // MARK: - Games

    static let mostFacts = 14, mostGames = 80

    /// The same game may be named a little differently from one day to the next.
    private func gameIndex(_ name: String, _ app: String) -> Int? {
        let words = Self.keywords(name), all = saved.games ?? []
        return all.indices.filter { all[$0].app == app || app.isEmpty || all[$0].app.isEmpty }
            .map { (index: $0, likeness: words.isEmpty ? 0 : Self.likeness(words, Self.keywords(all[$0].name))) }
            .filter { $0.likeness >= 0.6 }
            .max { $0.likeness < $1.likeness }?.index
    }

    public func gameNotes(_ name: String, app: String) -> [String] {
        gameIndex(name, app).map { (saved.games ?? [])[$0].facts } ?? []
    }

    public func keep(_ fact: String, about name: String, app: String) {
        let fact = String(fact.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces).prefix(140))
        let words = Self.keywords(fact)
        guard !words.isEmpty, !Self.keywords(name).isEmpty else { return }
        var games = saved.games ?? []
        if let index = gameIndex(name, app) {
            // A fact told again in other words replaces the old one.
            games[index].facts.removeAll { Self.likeness(Self.keywords($0), words) >= 0.7 }
            games[index].facts.append(fact)
            games[index].facts = Array(games[index].facts.suffix(Self.mostFacts))
            games[index].lastPlayed = now()
        } else {
            games.append(Game(name: String(name.prefix(60)), app: app, facts: [fact], lastPlayed: now()))
            if games.count > Self.mostGames { games = Array(games.sorted { $0.lastPlayed > $1.lastPlayed }.prefix(Self.mostGames)) }
        }
        saved.games = games
        save()
    }

    static let mostPlaces = 24

    public func gameControls(_ name: String, app: String, width: Double, height: Double) -> [GameControl] {
        guard let index = gameIndex(name, app) else { return [] }
        return ((saved.games ?? [])[index].places ?? []).filter { abs($0.width - width) < 2 && abs($0.height - height) < 2 }.map(\.control)
    }

    public func keep(_ control: GameControl, width: Double, height: Double, about name: String, app: String) {
        let title = String(control.name.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces).prefix(40))
        guard !title.isEmpty, !Self.keywords(name).isEmpty else { return }
        let place = Game.Place(control: GameControl(name: title, x: control.x.rounded(), y: control.y.rounded()), width: width, height: height)
        var games = saved.games ?? []
        let index: Int
        if let known = gameIndex(name, app) {
            index = known
        } else {
            games.append(Game(name: String(name.prefix(60)), app: app, facts: [], lastPlayed: now()))
            index = games.count - 1
        }
        // The same control told again is where it was seen last.
        var places = (games[index].places ?? []).filter { $0.control.name.lowercased() != title.lowercased() || $0.width != width || $0.height != height }
        places.append(place)
        games[index].places = Array(places.suffix(Self.mostPlaces))
        games[index].lastPlayed = now()
        if games.count > Self.mostGames { games = Array(games.sorted { $0.lastPlayed > $1.lastPlayed }.prefix(Self.mostGames)) }
        saved.games = games
        save()
    }

    // MARK: - Learning

    public func learn(_ task: FinishedTask) {
        let lines = task.instruction.split(separator: "\n").map(String.init)
        guard let first = lines.first else { return }
        // "Open Maps" and then "no, Safari": what looked like a success wasn't what was wanted.
        if lines.count > 1, let last = latest, task.instruction.hasPrefix(last.instruction + "\n"),
           let index = saved.recipes.firstIndex(where: { $0.id == last.recipe }) {
            saved.recipes[index].successes -= 1
            if saved.recipes[index].successes <= 0, saved.recipes[index].failures == 0 { saved.recipes.remove(at: index) } else { saved.recipes[index].failures += 1 }
            latest = nil
        }
        for step in task.steps where step.didNothing && !step.app.isEmpty {
            guard let words = step.words else { continue }
            if let index = saved.deadEnds.firstIndex(where: { $0.app == step.app && $0.step == words }) {
                saved.deadEnds[index].times += 1
                saved.deadEnds[index].lastSeen = now()
            } else {
                saved.deadEnds.append(DeadEnd(app: step.app, step: words, lastSeen: now()))
            }
        }
        // A tap that did something after all is no dead end.
        for step in task.steps where !step.didNothing {
            guard let words = step.words, let index = saved.deadEnds.firstIndex(where: { $0.app == step.app && $0.step == words }) else { continue }
            saved.deadEnds[index].times -= 1
            if saved.deadEnds[index].times <= 0 { saved.deadEnds.remove(at: index) }
        }
        if lines.count == 1 { learnRecipe(first, task) }
        trim()
        save()
    }

    private func learnRecipe(_ instruction: String, _ task: FinishedTask) {
        let useful = task.steps.filter { !$0.didNothing }
        let words = Self.keywords(instruction)
        guard !words.isEmpty else { return }
        let index = saved.recipes.firstIndex { Self.keywords($0.task) == words }
        if let failure = task.failure {
            // Only a way that is known can turn out to be a bad one.
            guard let index else { return }
            saved.recipes[index].failures += 1
            saved.recipes[index].problem = String(failure.prefix(120))
            saved.recipes[index].lastUsed = now()
            return
        }
        // One step is quicker decided than looked up, and a way with gaps can't be followed.
        let steps = useful.compactMap(\.words)
        guard (2...15).contains(steps.count), steps.count == useful.count else { return }
        let apps = Dictionary(grouping: useful.map(\.app).filter { !$0.isEmpty }) { $0 }
        let app = apps.max { ($0.value.count, $0.key) < ($1.value.count, $1.key) }?.key ?? ""
        if let index {
            // The shorter way is the better one, unless the old one has begun to fail.
            if steps.count <= saved.recipes[index].steps.count || saved.recipes[index].failures > 0 {
                saved.recipes[index].steps = steps
                saved.recipes[index].app = app
            }
            saved.recipes[index].successes += 1
            saved.recipes[index].seconds = task.seconds
            saved.recipes[index].lastUsed = now()
            latest = (task.instruction, saved.recipes[index].id)
        } else {
            let recipe = Recipe(task: String(instruction.prefix(160)), steps: steps, app: app, seconds: task.seconds, lastUsed: now())
            saved.recipes.append(recipe)
            latest = (task.instruction, recipe.id)
        }
    }

    private func trim() {
        if saved.recipes.count > Self.mostRecipes { saved.recipes = Array(recipes.prefix(Self.mostRecipes)) }
        if saved.deadEnds.count > Self.mostDeadEnds {
            saved.deadEnds = Array(saved.deadEnds.sorted { $0.lastSeen > $1.lastSeen }.prefix(Self.mostDeadEnds))
        }
    }

    private func save() {
        guard let file, let data = try? JSONEncoder().encode(saved) else { return }
        #if os(iOS)
        try? data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try? data.write(to: file, options: .atomic)
        #endif
    }

    // MARK: - Likeness

    private static let fillers: Set<String> = [
        "please", "ok", "okay", "now", "just", "um", "uh", "hey", "the", "a", "an", "my", "can", "you", "could", "would", "to", "for", "me", "and", "then",
        "لي", "طيب", "يلا", "ممكن", "رجاء", "من", "في", "على", "ثم",
    ]

    static func keywords(_ text: String) -> Set<String> { Set(SpokenText.words(text)).subtracting(fillers) }

    /// The share of words two tasks have in common.
    static func likeness(_ a: Set<String>, _ b: Set<String>) -> Double {
        guard !a.isEmpty, !b.isEmpty else { return 0 }
        return Double(a.intersection(b).count) / Double(a.union(b).count)
    }
}
