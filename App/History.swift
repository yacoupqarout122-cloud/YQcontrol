// Added for YQcontrol (2026).

import AgentLoop
import Combine
import Foundation

/// What the user asked for in the last seven days, newest first. Kept on this iPhone only.
@MainActor
final class History: ObservableObject {
    struct Entry: Codable, Identifiable, Equatable {
        enum State: String, Codable { case running, done, changed, stopped, failed }

        var id = UUID()
        var text: String
        var at = Date.now
        var typed = false
        var state = State.running
        var actions = 0
        var seconds = 0.0
        /// Why it failed.
        var note = ""
    }

    static let keepsKey = "keepsHistory"
    static let days = 7
    private static let limit = 300

    @Published private(set) var entries: [Entry] = []
    private let file: URL?
    private var wasInterrupted = false
    private var isKept: Bool { UserDefaults.standard.object(forKey: Self.keepsKey) as? Bool ?? true }

    init(file: URL? = History.defaultFile) {
        self.file = file
        guard isKept, let file, let data = try? Data(contentsOf: file),
              var saved = try? JSONDecoder().decode([Entry].self, from: data) else { return }
        // Whatever was running when the app was closed is over.
        for index in saved.indices where saved[index].state == .running { saved[index].state = .stopped }
        entries = saved
        trim()
    }

    nonisolated static var defaultFile: URL? {
        try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appending(path: "history.json")
    }

    /// A new command. One that was running has been changed by it.
    func began(_ text: String, typed: Bool) {
        if let first = entries.first, first.state == .running { entries[0].state = .changed }
        entries.insert(Entry(text: text, typed: typed), at: 0)
        wasInterrupted = false
        trim()
        save()
    }

    /// The engine finished a turn. An interrupted turn goes on in the next one, so it changes nothing.
    func ended(_ metrics: TaskMetrics) {
        guard metrics.outcome != .interrupted else {
            if let first = entries.first, metrics.instruction.hasSuffix(first.text) { wasInterrupted = true }
            return
        }
        // A question isn't the end of the task; the answer is a command of its own in this list.
        guard !metrics.waitsForAnswer else { return }
        let recent = entries.prefix(4)
        guard let index = recent.firstIndex(where: {
            ($0.state == .running || $0.state == .changed) && metrics.instruction.hasSuffix($0.text)
        }) else { return }
        entries[index].actions = metrics.actions
        entries[index].seconds = max(0, metrics.totalTime)
        if case .failed(let reason) = metrics.outcome {
            entries[index].state = .failed
            entries[index].note = reason
        } else {
            entries[index].state = .done
        }
        save()
    }

    /// The user stopped the task, or the session ended.
    func stopped() {
        guard let first = entries.first, first.state == .running else { return }
        entries[0].state = .stopped
        save()
    }

    /// Nothing is being worked on any more. What needed no turn of the engine, like "scroll down" or a
    /// change of the volume, was done; an interrupted turn that nothing followed was not.
    func settled() {
        guard let first = entries.first, first.state == .running else { return }
        entries[0].state = wasInterrupted ? .stopped : .done
        save()
    }

    func remove(_ id: UUID) {
        entries.removeAll { $0.id == id }
        save()
    }

    func clear() {
        entries = []
        save()
    }

    /// Call when the setting changes: what isn't kept is taken off the iPhone.
    func save() {
        guard let file else { return }
        guard isKept, !entries.isEmpty else {
            try? FileManager.default.removeItem(at: file)
            return
        }
        guard let data = try? JSONEncoder().encode(entries) else { return }
        try? data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    private func trim() {
        let oldest = Calendar.current.date(byAdding: .day, value: 1 - Self.days, to: Calendar.current.startOfDay(for: .now)) ?? .distantPast
        entries = Array(entries.filter { $0.at >= oldest }.prefix(Self.limit))
    }

    #if DEBUG
    func fill(with samples: [Entry]) { entries = samples }
    #endif
}

extension History.Entry {
    var symbol: String {
        switch state {
        case .running: "waveform"
        case .done: "checkmark"
        case .changed: "arrow.triangle.branch"
        case .stopped: "stop.fill"
        case .failed: "exclamationmark"
        }
    }

    var summary: String {
        switch state {
        case .running: return "Working on it"
        case .changed: return "Changed by what you said next"
        case .stopped: return "Stopped"
        case .failed: return note.isEmpty ? "Didn't finish" : note
        case .done:
            if actions == 0 { return "Done" }
            let taps = actions == 1 ? "1 action" : "\(actions) actions"
            return seconds < 0.1 ? "Done · \(taps)" : "Done · \(taps) · \(seconds.formatted(.number.precision(.fractionLength(1)))) s"
        }
    }
}
