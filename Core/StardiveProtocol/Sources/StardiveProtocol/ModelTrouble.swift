// Added for YQcontrol (2026).

import Foundation

/// What went wrong with the AI, in words the user can act on.
public enum ModelTrouble: String, Sendable, Equatable, CaseIterable {
    /// The connection to the AI failed.
    case offline
    /// The key is wrong, switched off or expired.
    case keyRefused
    /// There is no money or allowance left on the account or the key.
    case noCredit
    /// Too many requests in a short time, or for today.
    case tooMany
    /// No complete answer in time.
    case tooSlow
    /// The AI, or the company that runs it, is down.
    case unavailable
    /// The chosen AI doesn't exist any more, or can't be reached with these settings.
    case missing
    /// The AI refused this request.
    case refused
    /// The answer was empty, cut off or not in a form that can be carried out.
    case unusable

    /// Two or three words for the Dynamic Island.
    public var label: String {
        switch self {
        case .offline: "No connection"
        case .keyRefused: "AI key refused"
        case .noCredit: "No AI credit"
        case .tooMany: "AI limit reached"
        case .tooSlow: "AI too slow"
        case .unavailable: "AI is down"
        case .missing: "AI not found"
        case .refused: "AI refused"
        case .unusable: "Unclear AI answer"
        }
    }

    /// What it means and what helps, in one sentence.
    public var advice: String {
        switch self {
        case .offline: "The AI couldn't be reached. Check the internet connection."
        case .keyRefused: "The API key doesn't work. Check it in Settings."
        case .noCredit: "The AI account has no credit left. Add credit, or choose a free AI."
        case .tooMany: "The AI got too many requests. Wait a little, or choose another AI."
        case .tooSlow: "The AI took too long to answer."
        case .unavailable: "The AI is having trouble on its side. Try again soon, or choose another AI."
        case .missing: "This AI isn't available any more. Choose another one in Voice & AI."
        case .refused: "The AI wouldn't work on this request."
        case .unusable: "The AI answered with nothing that can be done."
        }
    }

    /// Whether asking again a moment later can help.
    public var canPass: Bool {
        switch self {
        case .offline, .tooMany, .tooSlow, .unavailable, .unusable: true
        case .keyRefused, .noCredit, .missing, .refused: false
        }
    }
}

/// An error of an `ActionModel` that knows what kind of trouble it is.
public protocol ModelTroubleError: Error {
    var trouble: ModelTrouble { get }
    /// How long the AI asked to be left alone, in seconds, when it said.
    var retryAfter: TimeInterval? { get }
}
