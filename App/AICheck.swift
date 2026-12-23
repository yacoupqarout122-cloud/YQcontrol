// Added for YQcontrol (2026).

import ActionModels
import Combine
import Foundation
import StardiveProtocol

/// Finds out what is wrong when the AI doesn't answer: the internet, the key, the credit, or one of the AIs.
@MainActor
final class AICheck: ObservableObject {
    struct Line: Identifiable, Equatable {
        enum State: Equatable {
            case waiting
            case good(String)
            case bad(String)
        }

        let id: String
        let symbol: String
        let title: String
        var state = State.waiting
    }

    @Published private(set) var lines: [Line] = []
    @Published private(set) var isRunning = false

    /// Asks everything a task needs, one after the other. Each AI gets one tiny question, which costs next to nothing.
    func run(models: [ChatCompletionsActionModel], key: String?) async {
        guard !isRunning else { return }
        isRunning = true
        defer { isRunning = false }
        lines = [Line(id: "net", symbol: "wifi", title: "Internet"), Line(id: "key", symbol: "key.fill", title: "OpenRouter key")]
            + models.map { Line(id: $0.name, symbol: "brain", title: $0.name) }

        let isOnline = await Self.reaches(URL(string: "https://openrouter.ai/api/v1/models")!)
        set("net", isOnline ? .good("Connected") : .bad(ModelTrouble.offline.advice))
        guard isOnline else { return stop("Needs the internet") }
        guard let key else {
            set("key", .bad("No key saved. Add it in Settings."))
            return stop("Needs a key")
        }
        let account = await Self.account(key: key)
        set("key", account)
        if case .bad = account { return stop("Needs a working key") }

        for model in models {
            let answer = await Self.ask(model)
            guard case .good(let works) = answer else { set(model.name, answer); continue }
            set(model.name, await Self.aim(model, works))
        }
    }

    private func set(_ id: String, _ state: Line.State) {
        guard let index = lines.firstIndex(where: { $0.id == id }) else { return }
        lines[index].state = state
    }

    private func stop(_ reason: String) {
        for index in lines.indices where lines[index].state == .waiting { lines[index].state = .bad(reason) }
    }

    nonisolated private static func reaches(_ url: URL) async -> Bool {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8)
        request.httpMethod = "HEAD"
        return (try? await URLSession.shared.data(for: request)) != nil
    }

    nonisolated private static func account(key: String) async -> Line.State {
        do {
            let (data, response) = try await URLSession.shared.data(for: KeyProvider.openRouter.request(key: key))
            return account(status: (response as? HTTPURLResponse)?.statusCode ?? 0, data: data)
        } catch {
            return .bad(ModelTrouble.offline.advice)
        }
    }

    /// What the key's own page says: whether it works and what is left on it.
    nonisolated static func account(status: Int, data: Data) -> Line.State {
        switch status {
        case 200: break
        case 401, 403: return .bad(ModelTrouble.keyRefused.advice)
        case 429: return .bad(ModelTrouble.tooMany.advice)
        default: return .bad("OpenRouter answered with error \(status).")
        }
        let json = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["data"] as? [String: Any]
        if let left = json?["limit_remaining"] as? Double {
            return left > 0.005 ? .good(String(format: "Works. $%.2f left on this key", left)) : .bad("This key has reached its spending limit.")
        }
        return .good(json?["is_free_tier"] as? Bool == true ? "Works. No credit bought yet: only free AIs answer" : "Works")
    }

    /// Shows an AI that answers a picture with two targets. What is found out is used from the next start on.
    nonisolated private static func aim(_ model: ChatCompletionsActionModel, _ works: String) async -> Line.State {
        // Which AI answers for the free backup changes from one time to the next.
        guard model.configuration.model != "openrouter/free" else { return .good(works) }
        guard let result = try? await AimTest.run(model) else { return .good(works + ". Its aim couldn't be tested") }
        AimTest.keep(result, for: model.configuration.model, writes: model.configuration.coordinates)
        return state(result, works)
    }

    nonisolated static func state(_ result: AimTest.Result, _ works: String) -> Line.State {
        switch result {
        case .hits(let off): .good(works + ". Good aim: \(off) points off")
        case .hitsIn(_, let off): .good(works + ". I corrected its aim: \(off) points off now. Start again to use it")
        case .misses: .bad(works + ", but it doesn't see where things are. Choose another AI for games")
        }
    }

    /// Shows the AI two buttons and has it press one.
    nonisolated static func ask(_ model: any ActionModel) async -> Line.State {
        let screen = Observation(jpeg: nil, width: 440, height: 956, elements: [
            ScreenElement(index: 1, kind: "Button", label: "Blue", x: 20, y: 200, width: 180, height: 50),
            ScreenElement(index: 2, kind: "Button", label: "Green", x: 240, y: 200, width: 180, height: 50),
        ], appBundleID: "check")
        let began = Date()
        do {
            for try await event in model.actions(for: ModelRequest(instruction: "Tap Green", observation: screen)) {
                guard case .action(let action) = event else { continue }
                let seconds = String(format: "%.1f", Date().timeIntervalSince(began))
                return action == .tap(element: 2) ? .good("Works. Answered in \(seconds) s") : .bad("Answers in \(seconds) s, but does the wrong thing")
            }
            return .bad(ModelTrouble.unusable.advice)
        } catch {
            guard let known = error as? any ModelTroubleError else { return .bad(error.localizedDescription) }
            return .bad(known.trouble.advice)
        }
    }
}
