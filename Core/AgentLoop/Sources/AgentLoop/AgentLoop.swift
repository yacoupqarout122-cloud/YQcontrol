// Modified for YQcontrol (2026): speech during a task pauses it, then the task carries on; stopping and
// carrying on by voice, questions to the user, and loops.

import Foundation
import GameBrains
import StardiveProtocol

/// Turns utterances into actions on the phone.
///
/// A loop is one long-lived session. Every utterance is an instruction or a correction; there
/// is no filter for speech meant for someone else.
///
/// **Turns.** A turn looks at the screen (with an image), asks the model for actions and
/// performs them as they stream in, each against the look the model saw. If the reply ends
/// without `done`, or the rest of a batch can no longer be trusted (see `ScreenTrust`), the
/// loop waits for the screen to settle, looks again and asks again with the steps completed so
/// far. A turn ends at `done`, a step limit, an error or an interruption. A turn that starts
/// within a moment of an action nobody waited out (the turn it interrupted was mid-batch, or a
/// local command just ran) also waits for the screen to settle before its first look.
///
/// **Starting while the user is still speaking.** With `AgentLoopConfig.startsWhileSpeaking`, a
/// turn starts from the partial transcript as soon as it has two words, and the model is told
/// the sentence is unfinished. Steps that cannot depend on the rest of the sentence run at
/// once: opening an app, tapping a control. Everything else is held until the sentence ends:
/// typing, `enter`, `say`, `done`, non-keypad coordinates, taps in X, anything risky,
/// and any step aimed at the name the transcript
/// ends in, since "open Google" may become "open Google Translate". If the sentence then ends
/// with the words the model was asked with, the held steps run; if the user said more, or the
/// recogniser revised what it heard, the model is asked again with the newer words and the
/// steps already performed. So when the user stops speaking, the app they named is usually
/// open already and the answer for the whole sentence is often already streaming. A `wait` in
/// such a reply is the model saying nothing is certain yet and is never carried out. Until
/// something is done on the phone, the model is asked again from the look it already has, for
/// up to `AgentLoopConfig.earlyLookLifetime`, rather than from a new one each time.
///
/// **Taps sent together.** The lines of a reply arrive within milliseconds of each other, and
/// the phone takes far longer over a tap. So when a tap is about to be performed, the taps that
/// follow it in the reply and have already arrived (or arrive within
/// `AgentLoopConfig.tapGatherPause` while the screen is still trusted) go to the phone in the
/// same request, up to `AgentLoopConfig.maxTapsTogether`. Only taps that would have been
/// performed one by one anyway are joined: each permitted by `ScreenTrust` after the ones before
/// it, aimed at something on the list, not risky, and not held for the end of the sentence. A
/// whole calculation costs about one tap's time. They cannot be interrupted part-way.
///
/// **Interruptions and corrections.** New speech always interrupts: the model request in
/// flight is cancelled and no queued action runs. Whether the utterance then corrects the
/// current task or starts a fresh one follows one rule:
///
/// - While a task is running, or within `AgentLoopConfig.correctionWindow` seconds of it ending
///   (done, error or step limit), the utterance is a correction. The next turn's instruction is
///   the earlier instruction with the utterance appended on a new line, and the steps already
///   performed stay in the history, so "open Maps" then "no wait, Safari" works even when Maps
///   finished opening first, and "try again" after an error means something.
/// - Otherwise the utterance starts a fresh task with an empty history. That includes any
///   utterance after the user dismissed the task with a stop command, `stop()`, the Cancel
///   button, or a "go home" or "scroll" command: a dismissed task is never corrected.
///
/// **Pausing for speech.** With `AgentLoopConfig.pausesForSpeech`, the first word heard during a
/// task pauses it at once and shows "Paused": the request in flight is cancelled, no queued
/// action runs, and nothing is asked or done while the user is still speaking. When the sentence
/// ends, the task carries on with it as a correction, as above. If it was only a filler ("okay",
/// "um") or asked to carry on ("keep going"), the task carries on unchanged, with the steps already
/// performed still in its history. When the sentence never ends, the pause does after
/// `pauseTimeout`: words that were heard count as said, so a lone "stop" still stops, and noise
/// is dropped.
///
/// **Stopping and carrying on.** An utterance that begins with a stop ends the task at once; what
/// follows it, as in "stop and scroll back up", is then a new instruction. The task is remembered:
/// "continue" goes back to it, and a correction ("no, Instagram") takes it up again with that added.
///
/// **Questions.** When the model asks the user something, the turn ends and the task waits up to
/// `AgentLoopConfig.questionTimeout`. The next utterance is the answer, and the task goes on from
/// where it was with the question and the answer added to its instruction.
///
/// **Loops.** "Every 10 seconds scroll to the next video" repeats until the user stops it: a gesture
/// when one is enough (see `RepeatRequest`), otherwise a turn of its own each time. A stop holds the
/// loop, and "return to the loop" starts it again. Any other request made meanwhile is carried out
/// first, and the loop then goes on by itself. While it runs, only speech that sounds like a request
/// counts (see `LocalCommand.isAddressed`), because the videos are heard too.
///
/// **Local commands** ("stop", "cancel", "never mind", "go home", "home", "scroll down",
/// "scroll up"; see `LocalCommand`) never reach the model. Each halts the current task and any
/// countdown first; the navigation ones then act on the phone.
///
/// **Risky actions.** Before an action the model announced with `confirm`, or that `RiskGate`
/// flags, the loop counts down `confirmationSeconds` with a `.confirming` status once per
/// second. The Cancel button, a stop command, a new utterance, or the first partial transcript
/// of new speech cancels the countdown, and the action is never performed.
///
/// **Status.** `statuses` starts with "Listening" and never repeats a status twice in a row.
/// While acting, `detail` is the utterance being worked on. A `say` shows its text, and if a
/// task said something, "Done" keeps that answer as its detail in place of the model's summary,
/// so an answer is not replaced the instant it appears.
public actor AgentLoop {
    /// What the Dynamic Island should show. Read by one consumer.
    public nonisolated let statuses: AsyncStream<AgentStatus>
    /// One value per task, when it ends. Read by one consumer.
    public nonisolated let metrics: AsyncStream<TaskMetrics>
    /// What the app around the loop has to do. Read by one consumer.
    public nonisolated let requests: AsyncStream<AgentRequest>

    private let phone: any PhoneControl
    private let model: any ActionModel
    private let config: AgentLoopConfig
    private let clock: any AgentClock
    private let memory: (any AgentMemory)?
    private let statusOutput: AsyncStream<AgentStatus>.Continuation
    private let metricsOutput: AsyncStream<TaskMetrics>.Continuation
    private let requestsOutput: AsyncStream<AgentRequest>.Continuation

    private var lastStatus = AgentStatus.listening
    private var assignment: Assignment?
    private var assignmentCount = 0
    /// The turn, local command or pause in progress. Each waits for the one it replaced to
    /// unwind before it starts, so two never use the phone at once.
    private var work: Task<Void, Never>?
    /// Pieces of work started and not yet finished, the cancelled ones still unwinding included.
    private var unfinishedWork = 0
    private var isCountingDown = false
    /// The turn that has the phone, or is queued for it, and the assignment it works on.
    private var activeTurn: (serial: Int, assignmentID: Int)?
    private var turnCount = 0
    /// Resumed when the user says more or finishes the sentence; see `nextSpeech()`.
    private var speechWaiter: CheckedContinuation<Void, Never>?
    /// Counts partials and utterances, so a waiter can tell that one arrived before it suspended.
    private var speechCount = 0
    private var glance: Glance?
    private var isGlancing = false
    /// When the loop last acted on the phone without waiting for the screen to settle
    /// afterwards; nil once it has waited.
    private var unsettledSince: Date?
    /// Whether the last thing performed was `open`, which returns only once the app is in front
    /// and its first screen is drawn (see `PhoneControl`): there is nothing left to wait out.
    private var lastTouchDrewItsScreen = false

    /// The assignment to go back to when the user has finished speaking; nil when not paused.
    private var pausedAssignmentID: Int?
    /// Counts what was heard while paused, so an older timeout can tell it was overtaken.
    private var pauseCount = 0

    /// What the user stopped last, for "continue" and for a correction after the stop.
    private var stopped: (assignment: Assignment, at: Date)?
    /// The loop the user asked for; kept while it is held, until another one replaces it.
    private var routine: Routine?
    /// The chess game played last, to take it up again after an interruption.
    private var chessGame: GamePlayer.ChessGame?
    /// Whether the loop is on hold because the user is speaking.
    private var routineIsPaused = false

    /// How long after an action the screen may still be moving. A turn that starts this soon
    /// after an action nobody waited out (an interrupted batch, a batch that ended in `done`, a
    /// local command) settles before it looks.
    private static let unsettledWindow: TimeInterval = 1.5
    private static let tapFreshness: TimeInterval = 2
    /// How long a stopped task can still be taken up again.
    private static let stoppedLifetime: TimeInterval = 600
    /// A loop gives up after this many rounds in a row that failed.
    private static let failedRounds = 3

    public init(
        phone: any PhoneControl,
        model: any ActionModel,
        config: AgentLoopConfig = .init(),
        clock: any AgentClock = SystemClock(),
        memory: (any AgentMemory)? = nil
    ) {
        self.phone = phone
        self.model = model
        self.config = config
        self.clock = clock
        self.memory = memory
        (statuses, statusOutput) = AsyncStream.makeStream()
        (metrics, metricsOutput) = AsyncStream.makeStream()
        (requests, requestsOutput) = AsyncStream.makeStream()
        statusOutput.yield(.listening)
    }

    deinit {
        statusOutput.finish()
        metricsOutput.finish()
        requestsOutput.finish()
    }

    // MARK: - What the app calls

    /// Acts on a finished utterance: a local command runs at once, anything else interrupts the
    /// running task and starts a turn. Returns immediately; the work runs in a task the loop owns.
    /// `isTyped` text is always meant for the loop, whatever it says. For `overOtherSound`, see `takes`.
    public func handle(utterance: String, isTyped: Bool = false, overOtherSound: Bool = false) {
        let heard = utterance.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !heard.isEmpty else { return }
        guard isTyped || takes(heard, overOtherSound: overOtherSound) else {
            if routineIsPaused || pausedAssignmentID != nil { resume() }
            return
        }
        if let rest = LocalCommand.afterStop(heard, anywhere: isLooping) {
            run(.stop, heard: heard)
            if !rest.isEmpty { handle(utterance: rest, isTyped: isTyped) }
            return
        }
        if let command = LocalCommand(utterance: heard) {
            run(command, heard: heard)
            return
        }

        let isAnswer = assignment?.question != nil
        if !isAnswer, LocalCommand.onlyCarriesOn(heard), carryOn(with: heard) { return }
        // In the middle of a task it belongs to that task, which the model finishes first.
        if !isAnswer, pausedAssignmentID == nil, let request = RepeatRequest.read(heard) {
            start(request)
            return
        }

        let now = clock.now()
        if var current = assignment, !current.isSpoken, activeTurn?.assignmentID == current.id {
            // A turn is already working from this sentence's partial transcript. It carries on
            // with the finished sentence; nothing is restarted.
            current.spoken = heard
            current.isSpoken = true
            current.spokenAt = now
            assignment = current
            speechMoved()
            return
        }
        begin(heard, isSpoken: true, at: now)
    }

    /// Whether an utterance will be acted on. While a loop runs, or a task runs `overOtherSound`, the
    /// microphone may hear a video or music; words that ask for nothing are then taken for that.
    public func takes(_ utterance: String, overOtherSound: Bool = false) -> Bool {
        if isLooping { return LocalCommand.isAddressed(utterance) }
        guard overOtherSound, let current = assignment, current.isSpoken, current.endedAt == nil, current.question == nil else { return true }
        return LocalCommand.isAddressed(utterance) || LocalCommand.corrects(utterance)
    }

    /// Starts a turn on `heard`: a correction of the current task while it accepts one,
    /// otherwise a fresh task. `isSpoken` is false when `heard` is the transcript so far of a
    /// sentence the user is still speaking.
    private func begin(_ heard: String, isSpoken: Bool, at now: Date) {
        if assignment == nil, LocalCommand.corrects(heard), let last = stopped, now.timeIntervalSince(last.at) <= Self.stoppedLifetime {
            // "Stop" and then "no, Instagram": the stopped task, put right.
            assignment = last.assignment
            assignment?.endedAt = nil
        }
        stopped = nil
        if var corrected = assignment, !corrected.isRound, corrected.acceptsCorrection(at: now, window: config.correctionWindow) {
            corrected.isContinued = corrected.endedAt == nil
            // A sentence whose turn died before it ended is replaced, not kept as an instruction line.
            if corrected.isSpoken { corrected.earlier = corrected.instruction }
            if let question = corrected.question {
                corrected.earlier += "\n(You asked: \(question) The answer follows.)"
                corrected.question = nil
            }
            corrected.spoken = heard
            corrected.isSpoken = isSpoken
            corrected.spokenAt = isSpoken ? now : nil
            corrected.endedAt = nil
            assignment = corrected
        } else {
            assignmentCount += 1
            assignment = Assignment(id: assignmentCount, spoken: heard, isSpoken: isSpoken, spokenAt: isSpoken ? now : nil)
        }
        guard let assignment else { return }
        startTurn(on: assignment, heard: heard, at: now)
    }

    /// Queues a turn that works on `assignment`, once the work in progress has unwound.
    private func startTurn(on assignment: Assignment, heard: String, at now: Date) {
        turnCount += 1
        activeTurn = (turnCount, assignment.id)
        let turn = Turn(
            serial: turnCount,
            assignmentID: assignment.id,
            heard: heard,
            startedAt: now,
            spokenAt: assignment.spokenAt,
            metrics: TaskMetrics(instruction: assignment.instruction, utteranceReceivedAt: now)
        )
        emit(.thinking(about: heard))
        startWork { await self.run(turn) }
    }

    /// Call with each partial transcript while the user is speaking.
    ///
    /// With `startsWhileSpeaking`, a partial of two or more words that is not a local command
    /// starts a turn (see "Starting while the user is still speaking" above), and later
    /// partials of the same sentence feed that turn. Otherwise, when the loop is idle it looks
    /// at the screen (it never acts), at most once per `glanceFreshness`, and the turn started
    /// next reuses the look if it is still that fresh, saving one observation. During a countdown, the first partial cancels the
    /// risky action, because the finished utterance would arrive too late to stop it; the task
    /// stays open to correction by that utterance.
    public func handle(partial: String, overOtherSound: Bool = false) {
        let heard = partial.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !heard.isEmpty, takes(heard, overOtherSound: overOtherSound) else { return }
        if isLooping {
            pauseLoop(hearing: heard)
            return
        }
        if isCountingDown {
            isCountingDown = false
            work?.cancel()
            speechMoved()
            assignment?.endedAt = clock.now()
            emit(.listening)
            return
        }
        if config.pausesForSpeech, pause(hearing: heard) { return }
        let now = clock.now()
        if config.startsWhileSpeaking, var current = assignment, !current.isSpoken, activeTurn?.assignmentID == current.id {
            guard current.spoken != heard else { return }
            current.spoken = heard
            assignment = current
            speechMoved()
            return
        }
        guard LocalCommand(utterance: heard) == nil else { return }
        if config.startsWhileSpeaking, Transcript.words(heard).count >= 2 {
            begin(heard, isSpoken: false, at: now)
            return
        }
        let hasFreshGlance = glance.map { now.timeIntervalSince($0.startedAt) < config.glanceFreshness } ?? false
        guard unfinishedWork == 0, !isGlancing, !hasFreshGlance else { return }
        isGlancing = true
        glance = Glance(startedAt: now, look: Task { try await self.takeGlance() })
    }

    /// Cancels the countdown before a risky action, which is then never performed, and ends the
    /// task. Does nothing when no countdown is running.
    public func cancelPendingConfirmation() {
        guard isCountingDown else { return }
        dismiss(showing: .halted("Cancelled", detail: lastStatus.detail))
    }

    /// Halts the current task and any countdown. The loop stays ready for the next utterance.
    public func stop() {
        dismiss(showing: .halted("Stopped", detail: ""))
    }

    // MARK: - Pausing for speech

    /// Pauses the running task, or keeps it paused, because the user is speaking. False when no
    /// task is running, or `heard` is still the sentence the task came from.
    private func pause(hearing heard: String) -> Bool {
        if pausedAssignmentID == nil {
            guard let current = assignment, current.isSpoken, current.endedAt == nil,
                  activeTurn?.assignmentID == current.id, current.spoken != heard else { return false }
            pausedAssignmentID = current.id
            work?.cancel()
            speechMoved()
        }
        showPause(hearing: heard)
        return true
    }

    /// Holds the loop while the user speaks to it.
    private func pauseLoop(hearing heard: String) {
        if !routineIsPaused {
            routineIsPaused = true
            work?.cancel()
            speechMoved()
        }
        showPause(hearing: heard)
    }

    private func showPause(hearing heard: String) {
        emit(.paused(hearing: heard))
        pauseCount += 1
        let count = pauseCount
        Task { [weak self, clock, config] in
            try? await clock.sleep(seconds: config.pauseTimeout)
            await self?.endPause(count, heard: heard)
        }
    }

    /// Ends a pause whose sentence never finished, unless more was heard since `count`.
    private func endPause(_ count: Int, heard: String) {
        guard count == pauseCount, pausedAssignmentID != nil || routineIsPaused else { return }
        if LocalCommand(utterance: heard) != nil || Transcript.words(heard).count >= 2 {
            handle(utterance: heard)
        } else {
            resume()
        }
    }

    /// Goes back to the paused task or loop as it was.
    private func resume() {
        if routineIsPaused {
            startWork { await self.goOn() }
            return
        }
        guard let current = assignment, current.id == pausedAssignmentID else { return }
        startTurn(on: current, heard: current.spoken, at: clock.now())
    }

    /// Goes on with what is paused, was stopped or is held: "continue", "return to the loop". False
    /// when there is nothing to go on with, and the words are then an utterance like any other.
    private func carryOn(with heard: String) -> Bool {
        if pausedAssignmentID != nil || routineIsPaused {
            resume()
            return true
        }
        // Only "um" or "okay", with nothing waiting for it.
        let said = LocalCommand.normalised(heard)
        if said.isEmpty { return unfinishedWork == 0 || assignment?.endedAt != nil }
        // "Yes" answers something; it brings nothing back.
        guard !["yes", "yeah", "نعم", "ايوه"].contains(said) else { return false }
        let now = clock.now()
        if !LocalCommand.meansTheLoop(heard), var last = stopped?.assignment, let at = stopped?.at,
           now.timeIntervalSince(at) <= Self.stoppedLifetime {
            stopped = nil
            last.endedAt = nil
            last.spokenAt = now
            assignment = last
            startTurn(on: last, heard: last.spoken, at: now)
            return true
        }
        guard routine?.isOn == false else { return false }
        routine?.isOn = true
        assignment = nil
        stopped = nil
        startWork { await self.goOn() }
        return true
    }

    // MARK: - Loops

    /// Whether a loop has the phone, rather than a request made while it runs.
    private var isLooping: Bool { routine?.isOn == true && (assignment == nil || assignment?.isRound == true) }

    private func start(_ request: RepeatRequest) {
        assignment = nil
        stopped = nil
        routine = Routine(request)
        startWork { await self.goOn() }
    }

    /// What follows when a piece of work is over: the loop, if one is on, or listening.
    private func goOn() async {
        guard routine?.isOn == true else {
            emit(.listening)
            return
        }
        assignment = nil
        var failures = 0
        while !Task.isCancelled, let current = routine, current.isOn {
            let next = clock.now().addingTimeInterval(current.request.seconds)
            emit(.looping(current.request.task, rounds: current.rounds, next: next))
            do {
                try await clock.sleep(seconds: current.request.seconds)
                try Task.checkCancellation()
                if let move = current.request.move {
                    emit(.acting(move, detail: current.request.task))
                    // Neither a scroll nor a flick uses the elements or the size of the screen.
                    let anyScreen = Observation(jpeg: nil, width: 0, height: 0, elements: [])
                    try await onPhone { try await self.phone.perform(move, decidedFrom: anyScreen) }
                    unsettledSince = clock.now()
                } else {
                    try await doRound(of: current.request.task)
                }
                routine?.rounds += 1
                failures = 0
            } catch {
                guard !Task.isCancelled, !(error is CancellationError) else { return }
                failures += 1
                let failure = TaskFailure.of(error)
                emit(.failed(failure))
                try? await clock.sleep(seconds: config.outcomePause)
                guard !Task.isCancelled else { return }
                if failures == Self.failedRounds { routine?.isOn = false }
            }
            assignment = nil
            activeTurn = nil
        }
        if !Task.isCancelled { emit(.listening) }
    }

    /// One round of a loop whose task takes the model.
    private func doRound(of task: String) async throws {
        let now = clock.now()
        assignmentCount += 1
        turnCount += 1
        assignment = Assignment(id: assignmentCount, spoken: task, isSpoken: true, spokenAt: now, isRound: true)
        activeTurn = (turnCount, assignmentCount)
        var turn = Turn(serial: turnCount, assignmentID: assignmentCount, heard: task, startedAt: now, spokenAt: now,
                        metrics: TaskMetrics(instruction: task, utteranceReceivedAt: now))
        try await pursue(&turn)
    }

    // MARK: - Work

    /// Cancels the work in progress and queues `body` to run once that work has unwound.
    private func startWork(_ body: @escaping @Sendable () async -> Void) {
        let previous = work
        previous?.cancel()
        speechMoved()
        isCountingDown = false
        pausedAssignmentID = nil
        routineIsPaused = false
        pauseCount += 1
        unfinishedWork += 1
        work = Task {
            await previous?.value
            await body()
            self.unfinishedWork -= 1
        }
    }

    /// Ends the task (it will not be corrected, only taken up again on request) and holds the loop,
    /// shows `status`, then returns to listening.
    private func dismiss(showing status: AgentStatus) {
        if let current = assignment, !current.isRound, current.endedAt == nil { stopped = (current, clock.now()) }
        routine?.isOn = false
        assignment = nil
        emit(status)
        startWork { await self.returnToListening() }
    }

    private func returnToListening() async {
        try? await clock.sleep(seconds: config.outcomePause)
        guard !Task.isCancelled else { return }
        await goOn()
    }

    private func emit(_ status: AgentStatus) {
        guard status != lastStatus else { return }
        lastStatus = status
        statusOutput.yield(status)
    }

    // MARK: - Local commands

    private func run(_ command: LocalCommand, heard: String) {
        switch command {
        case .stop:
            dismiss(showing: .halted("Stopped", detail: heard))
        case .home:
            runOnPhone(.home, heard: heard)
        case .scrollDown:
            // Content further down comes into view when the finger moves up.
            runOnPhone(scroll(.up), heard: heard)
        case .scrollUp:
            runOnPhone(scroll(.down), heard: heard)
        case .volume(let change, let steps):
            runOnPhone(.volume(change, steps: steps), heard: heard)
        case .closeApps:
            close(.closeApps)
        case .turnOff:
            close(.turnOff)
        }
    }

    /// Among videos, which the loop flicks through, one scroll is one video.
    private func scroll(_ direction: SwipeDirection) -> Action {
        if case .flick? = routine?.request.move { return .flick(direction) }
        return .swipe(direction)
    }

    /// Ends everything and has the app close all apps.
    private func close(_ request: AgentRequest) {
        dismiss(showing: .closing)
        routine = nil
        stopped = nil
        requestsOutput.yield(request)
    }

    /// Halts the current task, then performs one action the user asked for directly. A change of the
    /// volume leaves a task that was paused for it as it was.
    private func runOnPhone(_ action: Action, heard: String) {
        if case .volume = action, let current = assignment, current.id == pausedAssignmentID {
            emit(.acting(action, detail: heard))
            startWork {
                await self.performLocal(action, thenGoingOn: false)
                await self.takeUp(current)
            }
            return
        }
        assignment = nil
        emit(.acting(action, detail: heard))
        startWork {
            await self.performLocal(action)
        }
    }

    /// Goes on with a task that made way for a moment, unless something else came meanwhile.
    private func takeUp(_ task: Assignment) {
        guard !Task.isCancelled, assignment?.id == task.id, let current = assignment else { return }
        startTurn(on: current, heard: current.spoken, at: clock.now())
    }

    private func performLocal(_ action: Action, thenGoingOn: Bool = true) async {
        do {
            // A look still in flight is waited out, so the phone is never asked two things at
            // once, and dropped: it shows the screen before this action.
            _ = await collectGlance()
            try Task.checkCancellation()
            // Home and vertical paging use neither coordinates nor elements.
            let observation = Observation(jpeg: nil, width: 0, height: 0, elements: [])
            // Cancellation of the request doesn't undo a gesture that reached the phone.
            defer { unsettledSince = clock.now() }
            try await onPhone { try await self.phone.perform(action, decidedFrom: observation) }
            if thenGoingOn { await goOn() }
        } catch {
            guard !Task.isCancelled, let failure = error as? TaskFailure else { return }
            emit(.failed(failure))
            if thenGoingOn { await returnToListening() } else { try? await clock.sleep(seconds: config.outcomePause) }
        }
    }

    // MARK: - Turns

    /// Runs one turn to its end, reports its outcome and metrics, then returns to listening.
    private func run(_ start: Turn) async {
        var turn = start
        do {
            try Task.checkCancellation()
            try await pursue(&turn)
            turn.metrics.outcome = .done
        } catch {
            if turn.isDone {
                turn.metrics.outcome = .done
            } else if Task.isCancelled {
                turn.metrics.outcome = .interrupted
            } else {
                let failure = TaskFailure.of(error)
                end(turn.assignmentID)
                emit(.failed(failure))
                turn.metrics.outcome = .failed(failure.detail)
            }
        }
        if !Task.isCancelled { noteSentenceEnd(in: &turn) }
        if turn.metrics.outcome != .interrupted, !turn.metrics.waitsForAnswer { await remember(turn) }
        if activeTurn?.serial == turn.serial {
            if turn.startedAt != turn.spokenAt, let assignment { turn.metrics.instruction = assignment.instruction }
            activeTurn = nil
        }
        // Times are counted from the end of the sentence, or from the start of a turn whose
        // sentence never ended, so work done while the user was speaking shows as negative.
        let reference = turn.spokenAt ?? turn.startedAt
        turn.metrics.utteranceReceivedAt = reference
        turn.metrics.startedEarlyBy = max(0, reference.timeIntervalSince(turn.startedAt))
        turn.metrics.firstActionEmittedAfter = turn.firstEmittedAt?.timeIntervalSince(reference)
        turn.metrics.firstActionPerformedAfter = turn.firstPerformedAt?.timeIntervalSince(reference)
        turn.metrics.totalTime = clock.now().timeIntervalSince(reference)
        metricsOutput.yield(turn.metrics)
        guard !Task.isCancelled else { return }
        switch turn.sequel {
        case .none:
            await returnToListening()
        case .answer:
            await waitForAnswer(turn.assignmentID)
        case .loop(let request):
            stopped = nil
            routine = Routine(request)
            await goOn()
        case .request(let request):
            routine = nil
            requestsOutput.yield(request)
            await returnToListening()
        }
    }

    /// Hands the finished task to memory.
    private func remember(_ turn: Turn) async {
        guard let memory, let task = assignment, task.id == turn.assignmentID, !task.isRound else { return }
        let steps = zip(task.history, task.places).compactMap { step, place -> FinishedTask.Step? in
            guard step.action.touchesPhone else { return nil }
            if case .wait = step.action { return nil }
            let didNothing = step.outcome.hasPrefix("touch sent") || step.outcome.hasPrefix("failed") || step.outcome.hasPrefix("not tapped")
            return FinishedTask.Step(app: place.app, words: Self.words(for: step, isPrivate: place.isPrivate), didNothing: didNothing)
        }
        var failure: String?
        if case .failed(let reason) = turn.metrics.outcome { failure = reason }
        await memory.learn(FinishedTask(instruction: task.instruction, steps: steps, failure: failure,
                                        seconds: clock.now().timeIntervalSince(turn.spokenAt ?? turn.startedAt)))
    }

    /// A step as it can be told on another day: without what was typed, and nil for one that only makes
    /// sense on the screen it was done on.
    private static func words(for step: CompletedStep, isPrivate: Bool) -> String? {
        switch step.action {
        case .tap, .tapPoint, .doubleTap, .hold:
            let label = step.target.replacingOccurrences(of: "\n", with: " ")
            guard !isPrivate, !label.isEmpty, label.count <= 40 else { return nil }
            let verb = switch step.action {
            case .doubleTap: "double_tap"
            case .hold: "hold"
            default: "tap"
            }
            return "\(verb) \"\(label)\""
        case .type: return "type the text"
        case .enter: return "enter"
        case .swipe(let direction): return "swipe \(direction.rawValue)"
        case .flick(let direction): return "flick \(direction.rawValue)"
        case .open(let app): return "open \"\(app)\""
        case .home: return "home"
        case .back: return "back"
        case .clearText: return "clear"
        case .show(let panel): return "show \(panel.rawValue)"
        default: return nil
        }
    }

    /// Leaves the question up until the user has answered it, or for `questionTimeout`.
    private func waitForAnswer(_ assignmentID: Int) async {
        try? await clock.sleep(seconds: config.questionTimeout)
        guard !Task.isCancelled else { return }
        if assignment?.id == assignmentID { assignment?.question = nil }
        end(assignmentID)
        await goOn()
    }

    /// Looks, asks and acts until the model says `done`. Throws `TaskFailure` for a failure and
    /// `CancellationError` when the turn was interrupted.
    private func pursue(_ turn: inout Turn) async throws {
        let failure: (any Error)?
        do {
            try await lookAskAndAct(&turn)
            failure = nil
        } catch {
            failure = error
        }
        if turn.fingersInAnswer > 0 {
            // Nothing that was waiting for its turn is touched any more. This turn may be cancelled, and the
            // phone has to hear it all the same.
            let phone = phone
            await Task { await phone.letGo() }.value
        }
        if let failure { throw failure }
    }

    private func lookAskAndAct(_ turn: inout Turn) async throws {
        var observation = try await firstLook()
        var lookedAt = clock.now()
        var troubles = 0
        while true {
            emit(assignment?.game.map { .playing("\($0.name) · thinking") } ?? .thinking(about: heard(in: turn)))
            let before = observation
            let performed = turn.metrics.actions
            let end: BatchEnd
            do {
                end = try await runBatch(decidedFrom: observation, turn: &turn)
                troubles = 0
            } catch let failure as TaskFailure where failure.canPass && troubles < config.modelRetries {
                // What was done so far stands: the AI is asked again from a new look at the screen.
                try Task.checkCancellation()
                troubles += 1
                turn.metrics.recoveries += 1
                emit(.tryingAgain(after: failure))
                try await clock.sleep(seconds: max(failure.retryAfter ?? 0, Double(troubles) * 1.2))
                end = .lookAgain(afterTouching: turn.metrics.actions > performed)
            }
            if case .done = end { return }
            // Checked before settling and looking, which would only delay the error. Calls
            // made while the user was speaking are bounded by the speech itself.
            if assignment?.game != nil {
                assignment?.game?.looks += 1
                if (assignment?.game?.looks ?? 0) >= config.maxGameLooks {
                    // Every look costs a little, so the user decides now and then.
                    let question = "I've been playing for a while. Shall I go on?"
                    assignment?.game?.looks = 0
                    assignment?.question = question
                    turn.isDone = true
                    turn.metrics.waitsForAnswer = true
                    turn.sequel = .answer
                    emit(.asking(question))
                    return
                }
                observation = try await gameLook(after: observation, touched: turn.metrics.actions > performed)
                lookedAt = clock.now()
                continue
            }
            guard turn.metrics.modelCalls - turn.metrics.earlyModelCalls < config.maxModelCalls else {
                throw TaskFailure.limit("Stopped after \(config.maxModelCalls) model calls without finishing")
            }
            switch end {
            case .done:
                return
            case .reconsider(let checked):
                observation = checked
            case .askAgain where clock.now().timeIntervalSince(lookedAt) <= config.earlyLookLifetime:
                continue
            case .askAgain, .lookAgain(afterTouching: false):
                observation = try await onPhone { try await self.phone.observe(includeImage: true) }
            case .lookAgain(afterTouching: true) where lastTouchDrewItsScreen:
                observation = try await onPhone { try await self.phone.observe(includeImage: true) }
                unsettledSince = nil
            case .lookAgain(afterTouching: true):
                observation = try await settledLook()
            }
            if turn.metrics.actions > performed {
                noteTapResult(before: before, after: observation, turn: &turn)
            } else if !before.sameControls(as: observation) {
                turn.missedPoint = nil
            }
            lookedAt = clock.now()
        }
    }

    /// Cells of the board turned into points of the screen, and sticks kept short enough for a "stop".
    private func onGrid(_ action: Action) -> Action {
        if assignment?.game != nil, case .fingers(let paths, let seconds) = action, seconds > 4 { return .fingers(paths, seconds: 4) }
        guard let grid = assignment?.game?.grid else { return action }
        switch action {
        case .cell(let column, let row):
            return grid.centre(column: column, row: row).map { .tapPoint(x: $0.x, y: $0.y) } ?? action
        case .moveCell(let fromColumn, let fromRow, let toColumn, let toRow):
            guard let from = grid.centre(column: fromColumn, row: fromRow), let to = grid.centre(column: toColumn, row: toRow) else { return action }
            return .drag(fromX: from.x, fromY: from.y, toX: to.x, toY: to.y)
        default:
            return action
        }
    }

    /// The next look at a game. There is no waiting for the picture to come to rest, which it never does
    /// in many games, and the list of controls is left out when the game has none, which saves most of
    /// the time a look takes.
    private func gameLook(after last: Observation, touched: Bool) async throws -> Observation {
        // An ordinary move shows its effect within this time. While a finger holds the joystick, the look
        // comes later, just early enough for the next move to follow without a stop.
        let left = (assignment?.game?.fingersUntil).map { $0.timeIntervalSince(clock.now()) - (assignment?.game?.answerTime ?? 1.5) - 0.4 } ?? 0
        let rest = max(touched ? 0.3 : 0, min(left, 3))
        if rest > 0 { try await clock.sleep(seconds: rest) }
        try Task.checkCancellation()
        let hasControls = last.elements.count > 3
        var next = try await onPhone { hasControls ? try await self.phone.observe(includeImage: true) : try await self.phone.glimpse() }
        if next.appBundleID.isEmpty { next.appBundleID = last.appBundleID }
        unsettledSince = nil
        // A screen that was turned has its board somewhere else.
        if next.width != last.width { assignment?.game?.grid = nil }
        let picture = next.jpeg.flatMap(config.picture)
        if touched, let before = assignment?.game?.picture, let picture {
            assignment?.game?.effect = PictureChange.describe(before, picture)
        } else {
            // Read first: both at once is a crash.
            let isFirst = (assignment?.game?.looks ?? 0) <= 1
            assignment?.game?.effect = touched || isFirst ? "" : "you made no move"
        }
        assignment?.game?.picture = picture
        return next
    }

    /// Waits, with the configured strategy, for the screen to stop changing.
    private func settle() async throws {
        try await onPhone {
            try await self.config.settling.waitUntilSettled(phone: self.phone, clock: self.clock)
        }
        unsettledSince = nil
    }

    /// Waits for the screen to stop changing and returns a look at it.
    private func settledLook() async throws -> Observation {
        let look = try await onPhone {
            try await self.config.settling.settledLook(phone: self.phone, clock: self.clock)
        }
        unsettledSince = nil
        return look
    }

    private enum BatchEnd {
        case done
        case reconsider(Observation)
        /// The model must decide again from a new look. `afterTouching` is false when the batch
        /// performed nothing on the phone, so there is no change to wait out.
        case lookAgain(afterTouching: Bool)
        /// Nothing was performed; the same look can serve a revised instruction or target.
        case askAgain
    }

    /// Keep this on the ordinary action path so cancellation, countdowns, target freshness
    /// and action limits apply even when no model is needed.
    private func openPostComposer(on initial: Observation, turn: inout Turn) async throws -> BatchEnd {
        var screen = initial
        if !PostComposer.isX(screen) {
            let launch = ReplyEvents()
            launch.add(.action(.open(app: "X")))
            launch.end(.success(()))
            _ = try await carryOut(launch, decidedFrom: screen, askedWhileHearing: nil, turn: &turn)
            screen = try await onPhone { try await self.phone.observe(includeImage: false) }
        }
        if !PostComposer.editorVisible(screen), PostComposer.button(on: screen) == nil {
            try await clock.sleep(seconds: 0.15)
            try Task.checkCancellation()
            screen = try await onPhone { try await self.phone.observe(includeImage: false) }
        }
        let steps = ReplyEvents()
        if !PostComposer.editorVisible(screen) {
            guard let target = PostComposer.button(on: screen) else {
                throw TaskFailure.phone("Couldn't identify the Compose post button. Open X's Home tab and try again.")
            }
            steps.add(.action(.tap(element: target.index)))
        }
        steps.add(.action(.done(summary: "Post editor open")))
        steps.end(.success(()))
        let result = try await carryOut(steps, decidedFrom: screen, askedWhileHearing: nil, openingPost: true, turn: &turn)
        guard case .done = result else {
            throw TaskFailure.phone("Couldn't verify the post editor. Stopped without another tap.")
        }
        return .done
    }

    /// Makes one model call and performs the actions of its reply as they arrive.
    private func runBatch(decidedFrom observation: Observation, turn: inout Turn) async throws -> BatchEnd {
        try Task.checkCancellation()
        if try !sentenceHasEnded(for: turn), turn.metrics.earlyModelCalls >= config.maxEarlyModelCalls {
            // Enough asked on half a sentence; the next request waits for the whole of it.
            while try !sentenceHasEnded(for: turn) { try await nextSpeech() }
        }
        guard let assignment, try owns(turn) else { throw CancellationError() }
        noteSentenceEnd(in: &turn)
        let early = !assignment.isSpoken
        if PostComposer.requested(assignment.spoken, on: observation) {
            if early {
                _ = try await speechAfter(assignment.spoken, for: turn)
                return .askAgain
            }
            return try await openPostComposer(on: observation, turn: &turn)
        }
        let notes = await memory?.recall(assignment.instruction, app: observation.appBundleID) ?? []
        try Task.checkCancellation()
        guard try owns(turn) else { throw CancellationError() }
        var game = assignment.game?.context
        if let name = game?.name, let memory {
            let known = await memory.gameNotes(name, app: observation.appBundleID)
            let controls = await memory.gameControls(name, app: observation.appBundleID, width: observation.width, height: observation.height)
            game?.notes = known
            if !controls.isEmpty { game?.controls = controls }
        }
        try Task.checkCancellation()
        guard try owns(turn) else { throw CancellationError() }
        let request = ModelRequest(
            // A game goes on for hundreds of moves; only the latest ones matter.
            instruction: assignment.instruction, observation: observation, history: game == nil ? assignment.history : assignment.history.suffix(10),
            sentenceUnfinished: early, continuesTask: assignment.isContinued, notes: game == nil ? notes : [], game: game
        )
        turn.metrics.modelCalls += 1
        turn.fingersInAnswer = 0
        if game != nil { self.assignment?.game?.askedAt = clock.now() }
        if early { turn.metrics.earlyModelCalls += 1 }
        let call = ModelCall(model: model, request: request)
        // The request stops when the loop stops reading the reply early, and at the moment the
        // turn is interrupted, even if an action is in flight on the phone just then.
        defer { call.cancel() }
        return try await withTaskCancellationHandler {
            try await carryOut(call.events, decidedFrom: observation, askedWhileHearing: early ? assignment.spoken : nil, turn: &turn)
        } onCancel: {
            call.cancel()
        }
    }

    /// Performs a reply's actions in order, each against `observation`, until the reply ends,
    /// the model says `done`, or an action arrives that the screen can no longer be trusted for.
    ///
    /// `askedWhileHearing` is the transcript the model was asked with if the user was still
    /// speaking then. Such a reply was written without the end of the sentence, so until the
    /// sentence ends with those very words its actions are treated as described under "Starting
    /// while the user is still speaking".
    private func carryOut(
        _ reply: ReplyEvents,
        decidedFrom observation: Observation,
        askedWhileHearing: String?,
        openingPost: Bool = false,
        turn: inout Turn
    ) async throws -> BatchEnd {
        var trust = ScreenTrust.asObserved
        var announcedRisk: String?
        var sawAction = false
        var touchedPhone = false
        var expectsEditor = false
        // Nil once the sentence has ended as the model heard it; the reply is then an ordinary one.
        var heardThen = askedWhileHearing
        do {
            while let event = try await reply.next() {
                try Task.checkCancellation()
                guard case .action(let written) = event else {
                    if case .finished(let timing) = event { turn.metrics.modelTimings.append(timing) }
                    continue
                }
                // After `done` the reply is read to its end only to collect its timing.
                if turn.isDone { continue }
                if turn.firstEmittedAt == nil { turn.firstEmittedAt = clock.now() }
                sawAction = true
                let action = onGrid(written)

                if let asked = heardThen {
                    if PostComposer.requested(heard(in: turn), on: observation) {
                        return touchedPhone ? .lookAgain(afterTouching: true) : .askAgain
                    }
                    var speech = try speech(since: asked, for: turn)
                    // "wait" is the model saying that nothing is certain yet. It is never carried
                    // out: the model is asked again when the user has said more or has finished.
                    if case .wait = action { continue }
                    let needsRest = needsRestOfSentence(action, on: observation, heard: asked)
                    if needsRest, speech == .unchanged { speech = try await speechAfter(asked, for: turn) }
                    switch speech {
                    case .endedAsAsked:
                        heardThen = nil
                        noteSentenceEnd(in: &turn)
                    case .saidMore where !needsRest, .unchanged:
                        break
                    case .saidMore, .revised:
                        return touchedPhone ? .lookAgain(afterTouching: true) : .askAgain
                    }
                }

                switch action {
                case .done(let summary):
                    if expectsEditor {
                        let checked = try await settledLook()
                        let opened = openingPost ? PostComposer.editorVisible(checked) : checked.openedEditor(since: observation)
                        guard opened else { return .reconsider(checked) }
                    }
                    record(CompletedStep(action: action), for: turn.assignmentID)
                    end(turn.assignmentID)
                    turn.isDone = true
                    emit(.done(turn.answer ?? summary))
                case .say(let text):
                    record(CompletedStep(action: action), for: turn.assignmentID)
                    turn.answer = text
                    emit(.answering(text))
                case .ask(let question):
                    record(CompletedStep(action: action, outcome: "asked"), for: turn.assignmentID)
                    guard assignment?.isRound != true else { throw TaskFailure.model(question) }
                    if assignment?.id == turn.assignmentID { assignment?.question = question }
                    turn.isDone = true
                    turn.metrics.waitsForAnswer = true
                    turn.sequel = .answer
                    emit(.asking(question))
                case .repeatEvery(let seconds, let task):
                    record(CompletedStep(action: action), for: turn.assignmentID)
                    // The task of a round is what is being repeated already.
                    if assignment?.isRound != true { turn.sequel = .loop(RepeatRequest(seconds: seconds, task: task)) }
                    end(turn.assignmentID)
                    turn.isDone = true
                case .closeApps, .turnOff:
                    record(CompletedStep(action: action), for: turn.assignmentID)
                    end(turn.assignmentID)
                    turn.isDone = true
                    turn.sequel = .request(action == .closeApps ? .closeApps : .turnOff)
                    emit(.closing)
                case .note(let fact):
                    guard let game = assignment?.game, assignment?.id == turn.assignmentID else { continue }
                    if let memory {
                        await memory.keep(fact, about: game.name, app: observation.appBundleID)
                    } else if !game.notes.contains(fact) {
                        assignment?.game?.notes = game.notes.suffix(11) + [fact]
                    }
                    try Task.checkCancellation()
                case .control(let control):
                    guard let game = assignment?.game, assignment?.id == turn.assignmentID, observation.problem(with: .tapPoint(x: control.x, y: control.y)) == nil else { continue }
                    await memory?.keep(control, width: observation.width, height: observation.height, about: game.name, app: observation.appBundleID)
                    try Task.checkCancellation()
                    var known = assignment?.game?.controls ?? []
                    known.removeAll { $0.name.lowercased() == control.name.lowercased() }
                    assignment?.game?.controls = known.suffix(11) + [control]
                case .grid(let grid):
                    guard assignment?.game != nil, assignment?.id == turn.assignmentID else { continue }
                    let exact = observation.jpeg.flatMap(config.picture).map { grid.onLines(of: $0, width: observation.width) } ?? grid
                    assignment?.game?.grid = exact
                    record(CompletedStep(action: .grid(exact)), for: turn.assignmentID)
                case .cell, .moveCell:
                    record(CompletedStep(action: action, outcome: assignment?.game?.grid == nil
                        ? "failed: write grid with the edges of the board first" : "failed: the grid has no such cell"), for: turn.assignmentID)
                    return .lookAgain(afterTouching: touchedPhone)
                case .play(.other(let name)):
                    record(CompletedStep(action: action, outcome: "game mode is on"), for: turn.assignmentID)
                    if assignment?.id == turn.assignmentID, assignment?.game == nil {
                        let goesOn = await phone.fingersGoOn
                        try Task.checkCancellation()
                        assignment?.game = GameSession(name: name.isEmpty ? "this game" : name, picture: observation.jpeg.flatMap(config.picture), goesOn: goesOn)
                    }
                    emit(.playing(name.isEmpty ? "Game" : name))
                    return .lookAgain(afterTouching: touchedPhone)
                case .play(let game):
                    guard trust == .asObserved else { return .lookAgain(afterTouching: touchedPhone) }
                    switch try await play(game, turn: &turn) {
                    case .finished(let result):
                        record(CompletedStep(action: action, outcome: "the game is over: \(result)"), for: turn.assignmentID)
                        end(turn.assignmentID)
                        turn.isDone = true
                        turn.answer = result
                        emit(.answering(result))
                        emit(.done(result))
                    case .handedBack(let reason):
                        record(CompletedStep(action: action, outcome: reason), for: turn.assignmentID)
                        turn.handBacks += 1
                        guard turn.handBacks <= 4 else { throw TaskFailure.stuck("\(game.title): \(reason)") }
                        return .lookAgain(afterTouching: true)
                    }
                case .confirm(let what):
                    announcedRisk = what
                default:
                    guard trust.permits(action) else { return .lookAgain(afterTouching: touchedPhone) }
                    let inGame = assignment?.game != nil
                    guard inGame || turn.metrics.actions < config.maxActions else {
                        throw TaskFailure.limit("Stopped after \(config.maxActions) actions without finishing")
                    }
                    if let problem = observation.problem(with: action) {
                        record(CompletedStep(action: action, outcome: "failed: \(problem)"), for: turn.assignmentID)
                        return .lookAgain(afterTouching: touchedPhone)
                    }
                    if observation.repeatsEditorTap(action, missed: turn.unconfirmedEditor) {
                        throw TaskFailure.stuck("The editor didn't open. Stopped before tapping the same button again.")
                    }
                    // In a game the same button is pressed again and again, and nothing in the list of controls
                    // ever changes; there the AI is told what its moves did to the picture instead.
                    if inGame { turn.missedPoint = nil }
                    if turn.missedPoint?.repeats(action) == true {
                        turn.refusedTaps += 1
                        guard turn.refusedTaps <= 3 else {
                            throw TaskFailure.stuck("My taps don't do anything here. Stopped before tapping there again.")
                        }
                        record(CompletedStep(action: action, outcome: "not tapped: this spot was tried and nothing happened; do something else"), for: turn.assignmentID)
                        return touchedPhone ? .lookAgain(afterTouching: true) : .askAgain
                    }
                    if action.isTap, let conflict = observation.conflictingTap(action, instruction: heard(in: turn)) {
                        record(CompletedStep(action: action, outcome: conflict), for: turn.assignmentID)
                        return touchedPhone ? .lookAgain(afterTouching: true) : .askAgain
                    }
                    if config.confirmationSeconds > 0, let risk = announcedRisk ?? RiskGate.risk(of: action, in: observation) {
                        try await countDown(to: risk)
                    }
                    announcedRisk = nil
                    // Taps that follow in the same reply go to the phone with this one, as
                    // long as each would have been performed anyway: see `tapsTogether`.
                    var together = [action]
                    var trustAfter = trust.after(action, decidedFrom: observation)
                    while action.isTap, together.count < config.maxTapsTogether {
                        if trustAfter == .asObserved, config.tapGatherPause > 0 {
                            await reply.waitForArrival(upTo: config.tapGatherPause)
                            try Task.checkCancellation()
                            if let asked = heardThen, try speech(since: asked, for: turn) == .revised {
                                return touchedPhone ? .lookAgain(afterTouching: true) : .askAgain
                            }
                        }
                        let performed = turn.metrics.actions + together.count
                        guard let next = reply.takeArrivedAction(where: { tap in
                            guard tap.isTap, trustAfter.permits(tap), performed < config.maxActions,
                                  observation.problem(with: tap) == nil,
                                  turn.missedPoint?.repeats(tap) != true,
                                  !observation.repeatsEditorTap(tap, missed: turn.unconfirmedEditor),
                                  observation.conflictingTap(tap, instruction: heard(in: turn)) == nil,
                                  RiskGate.risk(of: tap, in: observation) == nil else { return false }
                            guard let asked = heardThen else { return true }
                            return !needsRestOfSentence(tap, on: observation, heard: asked)
                        }) else { break }
                        together.append(next)
                        trustAfter = trustAfter.after(next, decidedFrom: observation)
                    }
                    if !inGame, action.isTap, clock.now().timeIntervalSince(observation.capturedAt) >= Self.tapFreshness {
                        let fresh = try await onPhone { try await self.phone.observe(includeImage: false) }
                        guard (!openingPost || PostComposer.button(on: fresh) != nil),
                              together.allSatisfy({ fresh.stillShows($0, from: observation) }) else {
                            record(CompletedStep(action: action, outcome: "not tapped: target changed; choose from the new screen"),
                                   for: turn.assignmentID)
                            return .lookAgain(afterTouching: touchedPhone)
                        }
                        if let asked = heardThen, try speech(since: asked, for: turn) == .revised {
                            return touchedPhone ? .lookAgain(afterTouching: true) : .askAgain
                        }
                    }
                    if inGame {
                        emit(.playing("\(assignment?.game?.name ?? "Game") · \(action.statusLabel.lowercased())"))
                    } else if case .wait(let seconds) = action, seconds >= 1.5 {
                        emit(.waiting(until: clock.now().addingTimeInterval(seconds), detail: heard(in: turn)))
                    } else {
                        emit(.acting(action, detail: heard(in: turn)))
                    }
                    try await perform(together, decidedFrom: observation, turn: &turn)
                    expectsEditor = together.last.flatMap { observation.target(of: $0)?.editorKind } != nil
                    if trustAfter != .asObserved { turn.unconfirmedEditor = nil }
                    touchedPhone = true
                    // Several moves of one answer go through: a game waits for nobody.
                    trust = inGame ? .asObserved : trustAfter
                }
            }
        } catch {
            if Task.isCancelled { throw CancellationError() }
            if turn.isDone { return .done }
            if let failure = error as? TaskFailure { throw failure }
            guard let asked = heardThen else { throw TaskFailure.of(error) }
            // A request made on half a sentence may fail quietly: the model is asked again
            // once the user has said more.
            _ = try await speechAfter(asked, for: turn)
            return touchedPhone ? .lookAgain(afterTouching: true) : .askAgain
        }
        // A stream whose reader was cancelled ends quietly, so cancellation is checked here.
        try Task.checkCancellation()
        if turn.isDone { return .done }
        if let asked = heardThen {
            // Everything the words so far allow is done. If the user has said more meanwhile,
            // the model is asked again at once; otherwise waiting for more words is also the
            // time the screen needs to settle.
            if try speech(since: asked, for: turn) != .unchanged {
                return touchedPhone ? .lookAgain(afterTouching: true) : .askAgain
            }
            guard touchedPhone else {
                _ = try await speechAfter(asked, for: turn)
                return .askAgain
            }
            if lastTouchDrewItsScreen { unsettledSince = nil } else { try await settle() }
            _ = try await speechAfter(asked, for: turn)
            return .lookAgain(afterTouching: false)
        }
        guard sawAction else { throw TaskFailure.ai(.unusable, "no actions") }
        return .lookAgain(afterTouching: touchedPhone)
    }

    /// Lets the engine play. A game that is interrupted can be taken up again.
    private func play(_ game: BoardGame, turn: inout Turn) async throws -> GamePlayer.Result {
        emit(.playing(game.title))
        unsettledSince = clock.now()
        lastTouchDrewItsScreen = false
        let moves = MoveCount()
        let player = GamePlayer(phone: phone, clock: clock, picture: config.picture, thinking: config.gameThinking,
                                report: { [weak self] line in await self?.emit(.playing(line)) }, moved: { moves.add() })
        defer {
            turn.metrics.actions += moves.count
            if turn.firstPerformedAt == nil, moves.count > 0 { turn.firstPerformedAt = clock.now() }
        }
        do {
            switch game {
            case .chess(let asWhite, let position):
                return try await player.playChess(asWhite: asWhite, position: position, before: chessGame) { [weak self] in await self?.keep($0) }
            case .other:
                return .handedBack("")
            case .ticTacToe(let area, let cells):
                return try await player.playTicTacToe(in: area, cells: cells)
            case .connectFour(let area, let cells):
                return try await player.playConnectFour(in: area, cells: cells)
            }
        } catch {
            if Task.isCancelled { throw CancellationError() }
            throw error as? TaskFailure ?? .phone(TaskFailure.describe(error))
        }
    }

    private func keep(_ game: GamePlayer.ChessGame) { chessGame = game }

    // MARK: - Speech in progress

    /// What the user has said since a model request was made with the transcript `asked`.
    private enum Speech: Equatable {
        /// Still speaking, and nothing new was heard.
        case unchanged
        /// More words followed, and those of `asked` stand.
        case saidMore
        /// The recogniser changed words of `asked`.
        case revised
        /// The sentence ended with exactly the words of `asked`.
        case endedAsAsked
    }

    /// Whether `turn` is still the one working on the current assignment. Throws
    /// `CancellationError` when it is not: the task was dismissed or another turn took over.
    private func owns(_ turn: Turn) throws -> Bool {
        guard let assignment, assignment.id == turn.assignmentID, activeTurn?.serial == turn.serial else {
            throw CancellationError()
        }
        return true
    }

    private func sentenceHasEnded(for turn: Turn) throws -> Bool {
        guard let assignment, try owns(turn) else { throw CancellationError() }
        return assignment.isSpoken
    }

    private func speech(since asked: String, for turn: Turn) throws -> Speech {
        guard let assignment, try owns(turn) else { throw CancellationError() }
        if Transcript.sameWords(assignment.spoken, asked) { return assignment.isSpoken ? .endedAsAsked : .unchanged }
        return Transcript.extends(assignment.spoken, asked) ? .saidMore : .revised
    }

    /// Waits until the user has said more than `asked` or the sentence has ended.
    private func speechAfter(_ asked: String, for turn: Turn) async throws -> Speech {
        while true {
            let speech = try speech(since: asked, for: turn)
            if speech != .unchanged { return speech }
            try await nextSpeech()
        }
    }

    /// Suspends until the next partial or utterance. Throws `CancellationError` when the work
    /// is cancelled first.
    private func nextSpeech() async throws {
        try Task.checkCancellation()
        let seen = speechCount
        await withTaskCancellationHandler {
            await withCheckedContinuation { (wake: CheckedContinuation<Void, Never>) in
                if speechCount != seen || Task.isCancelled {
                    wake.resume()
                } else {
                    speechWaiter = wake
                }
            }
        } onCancel: {
            Task { await self.speechMoved() }
        }
        try Task.checkCancellation()
    }

    /// Wakes the turn waiting in `nextSpeech()`, if one is.
    private func speechMoved() {
        speechCount += 1
        speechWaiter?.resume()
        speechWaiter = nil
    }

    /// Whether an action from a reply written on the unfinished transcript `heard` must wait
    /// for the end of the sentence: it writes or reports something, it is risky, or it is aimed
    /// at the name the transcript ends in, which the next word may change.
    private func needsRestOfSentence(_ action: Action, on observation: Observation, heard: String) -> Bool {
        switch action {
        case .done, .say, .confirm, .note, .type, .enter, .ask, .repeatEvery, .closeApps, .turnOff, .link, .clearText,
             .doubleTap, .hold, .drag, .fingers, .play, .back, .flick, .volume, .show, .control, .grid, .cell, .moveCell:
            return true
        case .wait, .swipe, .home:
            return false
        case .open(let app):
            return Transcript.endsInside(heard, name: app)
        case .tap, .tapPoint:
            // In X, "create a new…" can still mean a post or a message.
            if PostComposer.isX(observation) { return true }
            if case .tapPoint(let x, let y) = action, !observation.isOnKeypad(x: x, y: y) { return true }
            if RiskGate.risk(of: action, in: observation) != nil { return true }
            guard let target = observation.target(of: action) else { return false }
            return Transcript.endsInside(heard, name: target.label)
        }
    }

    /// Records when the sentence a turn started early on ended, once it has.
    private func noteSentenceEnd(in turn: inout Turn) {
        guard turn.spokenAt == nil, let assignment, assignment.id == turn.assignmentID,
              activeTurn?.serial == turn.serial, assignment.isSpoken else { return }
        turn.spokenAt = assignment.spokenAt
    }

    /// The latest transcript of the sentence a turn works on, for the status detail.
    private func heard(in turn: Turn) -> String {
        guard let assignment, assignment.id == turn.assignmentID, activeTurn?.serial == turn.serial else { return turn.heard }
        return assignment.spoken
    }

    /// Shows the seconds left, once per second, before a risky action. Throws
    /// `CancellationError` when anything cancels the countdown.
    private func countDown(to what: String) async throws {
        isCountingDown = true
        for secondsLeft in stride(from: config.confirmationSeconds, to: 0, by: -1) {
            emit(.confirming(what, secondsLeft: secondsLeft))
            try await clock.sleep(seconds: 1)
            try Task.checkCancellation()
        }
        isCountingDown = false
    }

    /// Performs actions and records how they went, even when the turn is interrupted while
    /// they are in flight: the next turn's model should know what may have happened.
    ///
    /// `actions` is one action, or several taps for the phone to send together.
    private func perform(_ actions: [Action], decidedFrom observation: Observation, turn: inout Turn) async throws {
        func target(_ action: Action) -> String { observation.target(of: action)?.label ?? "" }
        func place(_ action: Action) -> StepPlace {
            let touched = observation.target(of: action)
            return StepPlace(app: observation.appBundleID, isPrivate: touched?.isKey == true || touched?.isTextInput == true && touched?.kind == "SecureTextField")
        }
        if let until = assignment?.game?.fingersUntil, actions.first?.isWalk != true {
            // Two sets of touches at once aren't possible: this one waits until the fingers have lifted.
            let left = until.timeIntervalSince(clock.now())
            if left > 0 { try await clock.sleep(seconds: left) }
            assignment?.game?.fingersUntil = nil
        }
        let began = clock.now()
        if let asked = assignment?.game?.askedAt {
            let took = began.timeIntervalSince(asked), usual = assignment?.game?.answerTime ?? took
            assignment?.game?.answerTime = usual * 0.6 + took * 0.4
            assignment?.game?.askedAt = nil
        }
        do {
            if case .fingers(_, let seconds)? = actions.first {
                // What an earlier answer still had in store is out of date.
                if turn.fingersInAnswer == 0 { await phone.letGo() }
                turn.fingersInAnswer += 1
                try await phone.perform(actions[0], decidedFrom: observation)
                if await phone.fingersGoOn {
                    if assignment?.game != nil {
                        let free = max(assignment?.game?.fingersUntil ?? began, clock.now())
                        assignment?.game?.fingersUntil = min(free.addingTimeInterval(seconds), clock.now().addingTimeInterval(12))
                    } else {
                        try await clock.sleep(seconds: seconds)
                    }
                }
            } else if actions.count == 1 {
                try await phone.perform(actions[0], decidedFrom: observation)
            } else {
                try await phone.perform(taps: actions, decidedFrom: observation)
            }
        } catch {
            if Task.isCancelled {
                unsettledSince = clock.now()
                for action in actions {
                    var outcome = "interrupted; it may not have happened"
                    if case .wait(let seconds) = action {
                        let left = max(0, seconds - clock.now().timeIntervalSince(began))
                        outcome = "interrupted with \(Int(left.rounded(.up))) seconds left"
                    }
                    record(CompletedStep(action: action, target: target(action), outcome: outcome), for: turn.assignmentID, at: place(action))
                }
                throw CancellationError()
            }
            let failure = TaskFailure.phone(TaskFailure.describe(error))
            for action in actions {
                record(CompletedStep(action: action, target: target(action), outcome: "failed: \(failure.detail)"), for: turn.assignmentID, at: place(action))
            }
            throw failure
        }
        unsettledSince = clock.now()
        if case .open? = actions.last { lastTouchDrewItsScreen = true } else { lastTouchDrewItsScreen = false }
        for action in actions { record(CompletedStep(action: action, target: target(action)), for: turn.assignmentID, at: place(action)) }
        turn.metrics.actions += actions.count
        if turn.firstPerformedAt == nil { turn.firstPerformedAt = clock.now() }
        try Task.checkCancellation()
    }

    /// Runs a phone request for a turn or local command. Its failure becomes a
    /// `TaskFailure.phone`; if the work was cancelled meanwhile, the result is discarded and
    /// `CancellationError` thrown.
    private func onPhone<T: Sendable>(_ request: @Sendable () async throws -> T) async throws -> T {
        do {
            let result = try await request()
            try Task.checkCancellation()
            return result
        } catch {
            if Task.isCancelled { throw CancellationError() }
            throw TaskFailure.phone(TaskFailure.describe(error))
        }
    }

    private func noteTapResult(before: Observation, after: Observation, turn: inout Turn) {
        let previousPoint = turn.missedPoint
        turn.missedPoint = nil
        guard assignment?.id == turn.assignmentID, let step = assignment?.history.last,
              step.action.isTap, step.outcome == "ok", let index = assignment?.history.indices.last else { return }
        if let target = before.target(of: step.action), target.editorKind != nil {
            let opened = after.openedEditor(since: before)
            if !opened, before.appBundleID == after.appBundleID { turn.unconfirmedEditor = target }
            assignment?.history[index].outcome = opened
                ? "editor opened" : "touch sent, no editor visible; check the screen before continuing"
        } else if before.sameControls(as: after), ScreenTrust.asObserved.after(step.action, decidedFrom: before) == .unknown {
            // Boards, maps and games are a picture to the phone: what happens there isn't in the list of controls.
            if let old = before.jpeg.flatMap(config.picture), let new = after.jpeg.flatMap(config.picture),
               PictureChange.between(old, new).share >= 0.0015 {
                assignment?.history[index].outcome = "ok, the picture shows \(PictureChange.describe(old, new))"
                return
            }
            assignment?.history[index].outcome = "touch sent, controls unchanged; do not blindly repeat"
            if case .tapPoint(let x, let y) = step.action, !before.keyboardVisible {
                turn.missedPoint = MissedPoint(x: x, y: y, previous: previousPoint)
            }
        }
    }

    /// Adds a step to the history of the assignment a turn belongs to. A turn that outlived its
    /// assignment (the user dismissed it) records nothing.
    private func record(_ step: CompletedStep, for assignmentID: Int, at place: StepPlace = StepPlace()) {
        guard assignment?.id == assignmentID else { return }
        assignment?.history.append(step)
        assignment?.places.append(place)
    }

    /// Marks an assignment as ended now, which starts its correction window.
    private func end(_ assignmentID: Int) {
        guard assignment?.id == assignmentID else { return }
        assignment?.endedAt = clock.now()
    }

    // MARK: - Looking

    /// The look a turn starts from: the glance taken during speech when it is fresh enough,
    /// otherwise a new observation. When the loop acted on the phone a moment ago and never
    /// waited for the result, the screen may still be moving, so no glance is trusted and the
    /// new observation is taken after settling.
    private func firstLook() async throws -> Observation {
        let glance = await collectGlance()
        try Task.checkCancellation()
        let now = clock.now()
        if let unsettledSince, now.timeIntervalSince(unsettledSince) < Self.unsettledWindow {
            return try await settledLook()
        } else if let glance, now.timeIntervalSince(glance.finishedAt) <= config.glanceFreshness {
            // Counted from when the look came back: a slow look (the Home Screen takes most of
            // a second) is no older than one made now would be.
            return glance.seen
        }
        return try await onPhone { try await self.phone.observe(includeImage: true) }
    }

    /// Takes the glance, if there is one, waiting for it to finish so that two requests to the
    /// phone never overlap. Nil when there was no glance or it failed.
    private func collectGlance() async -> (seen: Observation, finishedAt: Date)? {
        guard let glance else { return nil }
        self.glance = nil
        return try? await glance.look.value
    }

    private func takeGlance() async throws -> (seen: Observation, finishedAt: Date) {
        defer { isGlancing = false }
        let seen = try await phone.observe(includeImage: true)
        return (seen, clock.now())
    }
}

/// The instruction the loop is working on, kept after it ends so that a prompt follow-up can
/// correct it.
private struct Assignment {
    let id: Int
    /// The instruction lines from earlier utterances that the current one corrects; empty for
    /// a fresh task.
    var earlier = ""
    /// The utterance being worked on: its transcript so far while `isSpoken` is false.
    var spoken: String
    /// Whether the user has finished saying `spoken`.
    var isSpoken: Bool
    /// When they finished.
    var spokenAt: Date?
    /// Steps performed for this instruction across all of its turns, oldest first.
    var history: [CompletedStep] = []
    /// Where each step of `history` was done.
    var places: [StepPlace] = []
    /// When the last turn ended; nil while one is running.
    var endedAt: Date?
    /// What the model asked the user, until it is answered.
    var question: String?
    /// Whether `spoken` answers a question or changes a task that wasn't finished.
    var isContinued = false
    /// Whether this is one round of a loop.
    var isRound = false

    /// Set while a game is played in game mode; it stays when the user says something meanwhile.
    var game: GameSession?

    /// What the user asked for, with corrections on new lines.
    var instruction: String { earlier.isEmpty ? spoken : earlier + "\n" + spoken }

    func acceptsCorrection(at time: Date, window: TimeInterval) -> Bool {
        guard let endedAt else { return true }
        return time.timeIntervalSince(endedAt) <= window
    }
}

/// A game that is being played by the AI.
private struct GameSession {
    let name: String
    /// Facts about it, when there is no memory to keep them.
    var notes: [String] = []
    var looks = 0
    /// What the latest moves did.
    var effect = ""
    /// The picture they were made on.
    var picture: BoardImage?
    /// Whether sticks go on while the next things happen.
    var goesOn = false
    /// When the last of the fingers that were put down lifts.
    var fingersUntil: Date?
    /// How long the AI usually takes to its first move, and when it was asked.
    var answerTime: Double?
    var askedAt: Date?
    var controls: [GameControl] = []
    var grid: GameGrid?

    var context: GameContext { GameContext(name: name, notes: notes, effect: effect, controls: controls, grid: grid, goesOn: goesOn) }
}

private extension Action {
    var isWalk: Bool { if case .fingers = self { true } else { false } }
}

/// Where a step was done.
private struct StepPlace: Sendable {
    var app = ""
    /// Whether its name could give away something typed, such as a digit of a passcode.
    var isPrivate = false
}

/// Counts the moves of a game while it is played.
private final class MoveCount: @unchecked Sendable {
    private let lock = NSLock()
    private var moves = 0
    var count: Int { lock.withLock { moves } }
    func add() { lock.withLock { moves += 1 } }
}

/// The state of one turn, owned by the task that runs it.
private struct Turn: Sendable {
    let serial: Int
    let assignmentID: Int
    /// The transcript that started the turn, shown as the status detail.
    let heard: String
    let startedAt: Date
    /// When the sentence ended; nil while a turn started early is still hearing it.
    var spokenAt: Date?
    var metrics: TaskMetrics
    var firstEmittedAt: Date?
    var firstPerformedAt: Date?
    var unconfirmedEditor: ScreenElement?
    var missedPoint: MissedPoint?
    /// The text of the turn's latest `say`.
    var answer: String?
    /// Whether the model has declared the instruction complete, or ended the turn otherwise.
    var isDone = false
    var sequel = Sequel.none
    /// How often the game player needed the model's help.
    var handBacks = 0
    /// Taps left out because the same spot had done nothing before.
    var refusedTaps = 0
    /// How many sticks the latest answer has sent.
    var fingersInAnswer = 0

    /// What comes after the turn.
    enum Sequel: Sendable {
        case none
        /// The user's answer to a question.
        case answer
        case loop(RepeatRequest)
        case request(AgentRequest)
    }
}

/// Something done again and again.
private struct Routine {
    let request: RepeatRequest
    var rounds = 0
    /// False once the user has stopped it, until they ask for it back.
    var isOn = true

    init(_ request: RepeatRequest) { self.request = request }
}

/// A look at the screen taken while the user was still speaking.
private struct Glance {
    let startedAt: Date
    /// The look and when it came back.
    let look: Task<(seen: Observation, finishedAt: Date), Error>
}
