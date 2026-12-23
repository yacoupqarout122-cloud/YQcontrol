// Modified for YQcontrol (2026): can ask the second model early, and leaves out a model that can't work for a while.

import Foundation
import StardiveProtocol

/// Answers with `primary`, or with `secondary` when the primary fails before its first action.
///
/// Any failure before the first action falls back: rate limiting, timeouts, network and HTTP
/// errors alike. After the primary is rate limited, requests go straight to the secondary until
/// the limit window has passed: the `Retry-After` the endpoint gave, or `rateLimitWindow` when it
/// gave none. If the primary fails after emitting actions, its error propagates, because those
/// actions may already have run. Cancellation never falls back. The events, including
/// `.finished`, are those of whichever model answered.
///
/// With `hedgeDelay`, a primary that has not acted within that many seconds gets company: the
/// secondary is asked too, and whichever emits an action first gives the whole answer.
public struct FallbackActionModel: ActionModel {
    public let primary: any ActionModel
    public let secondary: any ActionModel
    /// Seconds to keep using the secondary after a rate limit that came without `Retry-After`.
    public let rateLimitWindow: TimeInterval
    /// Seconds the primary has to its first action before the secondary is asked as well; nil waits for it to fail.
    public let hedgeDelay: TimeInterval?
    private let limit = RateLimit()
    private let now: @Sendable () -> Date

    public var name: String { "\(primary.name) or \(secondary.name)" }

    public init(primary: any ActionModel, secondary: any ActionModel, rateLimitWindow: TimeInterval = 60, hedgeDelay: TimeInterval? = nil) {
        self.init(primary: primary, secondary: secondary, rateLimitWindow: rateLimitWindow, hedgeDelay: hedgeDelay, now: { Date() })
    }

    /// Reads the time from `now`; tests pass a fake clock.
    init(primary: any ActionModel, secondary: any ActionModel, rateLimitWindow: TimeInterval, hedgeDelay: TimeInterval? = nil,
         now: @escaping @Sendable () -> Date) {
        self.primary = primary
        self.secondary = secondary
        self.rateLimitWindow = rateLimitWindow
        self.hedgeDelay = hedgeDelay
        self.now = now
    }

    public func warmUp() async {
        async let first: Void = primary.warmUp()
        async let second: Void = secondary.warmUp()
        _ = await (first, second)
    }

    public func actions(for request: ModelRequest) -> AsyncThrowingStream<ModelEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    if let hedgeDelay {
                        try await race(request, after: hedgeDelay) { continuation.yield($0) }
                    } else {
                        try await run(request) { continuation.yield($0) }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func run(_ request: ModelRequest, emit: (ModelEvent) -> Void) async throws {
        if await limit.isActive(at: now()) {
            try await forward(secondary.actions(for: request), emit: emit)
            return
        }
        var emittedAction = false
        do {
            for try await event in primary.actions(for: request) {
                if case .action = event { emittedAction = true }
                emit(event)
            }
            try Task.checkCancellation()
        } catch {
            guard !emittedAction, !(error is CancellationError), !Task.isCancelled else { throw error }
            await note(error)
            do {
                try await forward(secondary.actions(for: request), emit: emit)
            } catch let second {
                if second is CancellationError || Task.isCancelled { throw second }
                throw ActionModelError.moreTelling(error, second)
            }
        }
    }

    /// Leaves the primary out for as long as its failure is sure to repeat.
    private func note(_ error: Error) async {
        guard let error = error as? ActionModelError else { return }
        switch error.trouble {
        case .tooMany: await limit.activate(until: now().addingTimeInterval(error.retryAfter ?? rateLimitWindow))
        case .noCredit, .missing, .keyRefused: await limit.activate(until: now().addingTimeInterval(rateLimitWindow * 5))
        default: break
        }
    }

    /// Asks the primary, and the secondary once `delay` has passed or the primary has failed.
    private func race(_ request: ModelRequest, after delay: TimeInterval, emit: @escaping @Sendable (ModelEvent) -> Void) async throws {
        if await limit.isActive(at: now()) {
            try await forward(secondary.actions(for: request), emit: emit)
            return
        }
        let race = Race()
        // Each task returns whether it gave the answer.
        try await withThrowingTaskGroup(of: Bool.self) { group in
            group.addTask {
                do {
                    return try await Self.run(primary, as: .primary, on: request, in: race, emit: emit)
                } catch {
                    await note(error)
                    if race.endsWithFailure(of: .primary, error) || error is CancellationError { throw race.moreTelling(error) }
                    return false
                }
            }
            group.addTask {
                let start = ContinuousClock.now
                while !race.hasFailed(.primary), ContinuousClock.now - start < .seconds(delay) {
                    try await Task.sleep(for: .milliseconds(20))
                }
                guard race.isOpen else { return false }
                do {
                    return try await Self.run(secondary, as: .secondary, on: request, in: race, emit: emit)
                } catch {
                    if race.endsWithFailure(of: .secondary, error) || error is CancellationError { throw race.moreTelling(error) }
                    return false
                }
            }
            while let answered = try await group.next() {
                if answered { group.cancelAll(); return }
            }
        }
        try Task.checkCancellation()
    }

    /// Emits the reply of `model` if its first action is the first of the two. False when it wasn't.
    private static func run(_ model: any ActionModel, as runner: Race.Runner, on request: ModelRequest, in race: Race,
                            emit: @Sendable (ModelEvent) -> Void) async throws -> Bool {
        for try await event in model.actions(for: request) {
            guard race.claim(runner) else { return false }
            emit(event)
        }
        try Task.checkCancellation()
        return race.claim(runner)
    }

    private func forward(_ events: AsyncThrowingStream<ModelEvent, Error>, emit: (ModelEvent) -> Void) async throws {
        for try await event in events { emit(event) }
        try Task.checkCancellation()
    }
}

/// When the primary's rate limit ends, shared by copies of a `FallbackActionModel`.
private actor RateLimit {
    private var until: Date?

    func isActive(at now: Date) -> Bool {
        guard let until else { return false }
        return now < until
    }

    func activate(until end: Date) {
        until = max(until ?? end, end)
    }
}

/// Which of two models answers: the first to emit anything, or neither when both fail.
private final class Race: @unchecked Sendable {
    enum Runner { case primary, secondary }

    private let lock = NSLock()
    private var winner: Runner?
    private var failed: [Runner] = []
    private var errors: [Error] = []

    var isOpen: Bool { lock.withLock { winner == nil } }

    func hasFailed(_ runner: Runner) -> Bool { lock.withLock { failed.contains(runner) } }

    /// True when the answer is `runner`'s, taking it if nobody has.
    func claim(_ runner: Runner) -> Bool {
        lock.withLock {
            if winner == nil { winner = runner }
            return winner == runner
        }
    }

    /// Notes a failure. True when there is nobody left to answer: `runner` had begun to, or the other failed too.
    func endsWithFailure(of runner: Runner, _ error: Error) -> Bool {
        lock.withLock {
            failed.append(runner)
            if winner == nil { errors.append(error) }
            return winner == runner || failed.count == 2
        }
    }

    /// The failure to report: `error`, or an earlier one of the other model that says more.
    func moreTelling(_ error: Error) -> Error {
        guard !(error is CancellationError) else { return error }
        return lock.withLock { errors.reduce(error) { ActionModelError.moreTelling($1, $0) } }
    }
}
