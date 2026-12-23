// Modified for YQcontrol (2026): says what kind of trouble it is.

import Foundation
import StardiveProtocol

/// Why a hosted action model produced no complete reply.
public enum ActionModelError: Error, Equatable, LocalizedError {
    /// The endpoint answered HTTP 429. `retryAfter` is how long it asked callers to wait, in
    /// seconds, when it said.
    case rateLimited(retryAfter: TimeInterval?, message: String)
    /// The endpoint answered with another non-success HTTP status.
    case http(status: Int, message: String)
    /// The reply did not finish within the configured timeout, in seconds.
    case timedOut(seconds: TimeInterval)
    /// The connection failed before or during the reply.
    case network(String)
    /// The stream reported an error, carried data that is not a chat-completions chunk, ended
    /// early, or was cut off by the token limit before any action.
    case badReply(String)

    /// The HTTP status, for `rateLimited` and `http`.
    public var status: Int? {
        switch self {
        case .rateLimited: 429
        case .http(let status, _): status
        default: nil
        }
    }

    /// Which of two failures tells the user more, when a model and its backup both failed: one that
    /// waiting doesn't cure, such as an empty account, says more than a busy server.
    static func moreTelling(_ first: Error, _ second: Error) -> Error {
        guard let first = first as? ActionModelError, let second = second as? ActionModelError else { return second }
        return !first.trouble.canPass && second.trouble.canPass ? first : second
    }

    public var errorDescription: String? {
        switch self {
        case .rateLimited(let retryAfter, let message):
            "Rate limited (HTTP 429)\(retryAfter.map { ", retry after \(Int($0.rounded(.up))) s" } ?? ""): \(message)"
        case .http(let status, let message): "HTTP \(status): \(message)"
        case .timedOut(let seconds): "No complete reply within \(Int(seconds)) s"
        case .network(let reason): "Network error: \(reason)"
        case .badReply(let reason): "Bad reply: \(reason)"
        }
    }
}

extension ActionModelError: ModelTroubleError {
    public var trouble: ModelTrouble {
        switch self {
        case .rateLimited: .tooMany
        case .timedOut: .tooSlow
        case .network: .offline
        case .http(let status, let message):
            switch status {
            case 401: .keyRefused
            case 402: .noCredit
            case 403: Self.isAboutMoney(message) ? .noCredit : .refused
            case 404: .missing
            case 408, 504, 524: .tooSlow
            case 429: .tooMany
            case 500...: .unavailable
            default: .refused
            }
        case .badReply(let reason):
            // Trouble that starts after the answer has begun is reported inside the answer.
            if Self.isAboutMoney(reason) { .noCredit }
            else if ["(429)", "rate limit", "rate-limit"].contains(where: reason.lowercased().contains) { .tooMany }
            else if ["(500)", "(502)", "(503)", "(504)", "overloaded", "unavailable"].contains(where: reason.lowercased().contains) { .unavailable }
            else { .unusable }
        }
    }

    public var retryAfter: TimeInterval? {
        if case .rateLimited(let seconds, _) = self { return seconds }
        return nil
    }

    private static func isAboutMoney(_ text: String) -> Bool {
        let text = text.lowercased()
        return ["(402)", "insufficient credit", "requires more credits", "limit exceeded (total", "key limit exceeded", "budget"].contains(where: text.contains)
    }
}
