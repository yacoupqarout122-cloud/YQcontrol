// Modified for YQcontrol (2026): pauses, questions, waits and loops.

import Foundation
import StardiveProtocol

/// Why a task ended without finishing. The text is short and fit to show the user.
enum TaskFailure: Error, Equatable {
    case model(String)
    /// The AI failed, and this is what kind of trouble it was. The text is the technical detail.
    case ai(ModelTrouble, String, retryAfter: TimeInterval? = nil)
    case phone(String)
    case limit(String)
    /// The phone works, but the task can't go on from here.
    case stuck(String)

    var label: String {
        switch self {
        case .model: "AI Problem"
        case .ai(let trouble, _, _): trouble.label
        case .phone: "Phone Error"
        case .limit: "Step Limit"
        case .stuck: "Stuck"
        }
    }

    var detail: String {
        switch self {
        case .model(let text), .phone(let text), .limit(let text), .stuck(let text): text
        case .ai(let trouble, let text, _): text.isEmpty ? trouble.advice : "\(trouble.advice) (\(text))"
        }
    }

    /// Whether the same request may work a moment later.
    var canPass: Bool {
        guard case .ai(let trouble, _, let wait) = self else { return false }
        return trouble.canPass && (wait ?? 0) <= 20
    }

    var retryAfter: TimeInterval? {
        guard case .ai(_, _, let wait) = self else { return nil }
        return wait
    }

    /// What a failed AI request means.
    static func of(_ error: any Error) -> TaskFailure {
        if let failure = error as? TaskFailure { return failure }
        guard let known = error as? any ModelTroubleError else { return .model(describe(error)) }
        return .ai(known.trouble, describe(error), retryAfter: known.retryAfter)
    }

    /// One bounded line saying what a phone or model implementation reported.
    static func describe(_ error: any Error) -> String {
        let text = (error as? LocalizedError)?.errorDescription
            ?? (error as? URLError)?.localizedDescription
            ?? String(describing: error)
        let line = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? "Unknown error"
        return line.count > 120 ? line.prefix(119) + "\u{2026}" : line
    }
}

extension Action {
    /// One or two words for the Dynamic Island while this action runs.
    var statusLabel: String {
        switch self {
        case .tap, .tapPoint: "Tapping"
        case .type: "Typing"
        case .enter: "Entering"
        case .swipe, .flick: "Scrolling"
        case .doubleTap: "Tapping"
        case .hold: "Holding"
        case .drag: "Dragging"
        case .fingers: "Moving"
        case .play: "Playing"
        case .note, .control, .grid: "Learning"
        case .cell: "Tapping"
        case .moveCell: "Dragging"
        case .back: "Going Back"
        case .clearText: "Clearing"
        case .volume(let change, _): change == .up ? "Volume up" : "Volume down"
        case .show: "Opening"
        case .link: "Opening"
        case .ask: "Question"
        case .repeatEvery: "Looping"
        case .closeApps, .turnOff: "Closing"
        case .home: "Going Home"
        case .open(let app): "Opening \(app)"
        case .wait: "Waiting"
        case .confirm: "Confirming"
        case .say: "Answering"
        case .done: "Done"
        }
    }
}

extension AgentStatus {
    static let listening = AgentStatus(phase: .listening, label: "Listening")

    /// The task is on hold while the user speaks. `heard` is their sentence so far.
    static func paused(hearing heard: String) -> AgentStatus {
        AgentStatus(phase: .listening, label: "Paused", detail: heard)
    }

    /// The AI failed and is asked again in a moment.
    static func tryingAgain(after failure: TaskFailure) -> AgentStatus {
        AgentStatus(phase: .thinking, label: "Trying again", detail: "\(failure.label). I'm asking again.")
    }

    static func thinking(about heard: String) -> AgentStatus {
        AgentStatus(phase: .thinking, label: "Thinking", detail: heard)
    }

    /// `detail` is the utterance being worked on, or the text of a `say`.
    static func acting(_ action: Action, detail: String) -> AgentStatus {
        AgentStatus(phase: .acting, label: action.statusLabel, detail: detail)
    }

    static func playing(_ detail: String) -> AgentStatus {
        AgentStatus(phase: .acting, label: "Playing", detail: detail)
    }

    /// An answer to the user, fit to read out.
    static func answering(_ text: String) -> AgentStatus {
        AgentStatus(phase: .acting, label: "Answering", detail: text, isForUser: true)
    }

    /// The task waits for the user to answer.
    static func asking(_ question: String) -> AgentStatus {
        AgentStatus(phase: .listening, label: "Question", detail: question, isForUser: true)
    }

    /// A wait the user can watch run down.
    static func waiting(until end: Date, detail: String) -> AgentStatus {
        AgentStatus(phase: .acting, label: "Waiting", detail: detail, until: end)
    }

    /// Between two rounds of a loop.
    static func looping(_ task: String, rounds: Int, next: Date) -> AgentStatus {
        AgentStatus(phase: .acting, label: "Looping", detail: rounds == 0 ? task : "\(task) \u{00B7} \(rounds) done", until: next)
    }

    /// Everything is about to be closed.
    static let closing = AgentStatus(phase: .done, label: "Turning off", detail: "Closing every app, then myself.")

    static func confirming(_ what: String, secondsLeft: Int) -> AgentStatus {
        AgentStatus(phase: .confirming, label: "Confirming", detail: what, countdown: Double(secondsLeft))
    }

    static func done(_ detail: String) -> AgentStatus {
        AgentStatus(phase: .done, label: "Done", detail: detail)
    }

    /// The user halted the task: "Stopped" or "Cancelled".
    static func halted(_ label: String, detail: String) -> AgentStatus {
        AgentStatus(phase: .done, label: label, detail: detail)
    }

    static func failed(_ failure: TaskFailure) -> AgentStatus {
        AgentStatus(phase: .error, label: failure.label, detail: failure.detail)
    }
}
