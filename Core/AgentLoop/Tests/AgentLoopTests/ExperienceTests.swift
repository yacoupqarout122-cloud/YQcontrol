// Added for YQcontrol (2026).

import XCTest
import StardiveProtocol
@testable import AgentLoop

/// An error that says what kind of trouble it is.
private struct Trouble: ModelTroubleError, LocalizedError {
    let trouble: ModelTrouble
    var retryAfter: TimeInterval? = nil
    var errorDescription: String? { "HTTP \(trouble)" }
}

/// Fails a number of times, then answers from a script.
private final class ShakyModel: ActionModel, @unchecked Sendable {
    let name = "shaky"
    private let lock = NSLock()
    private var failures: [Trouble]
    let inner = FakeModel()
    let calls = Log<ModelRequest>()

    init(_ failures: [Trouble]) { self.failures = failures }

    func actions(for request: ModelRequest) -> AsyncThrowingStream<ModelEvent, Error> {
        calls.append(request)
        if let failure = lock.withLock({ failures.isEmpty ? nil : failures.removeFirst() }) { return AsyncThrowingStream { $0.finish(throwing: failure) } }
        return inner.actions(for: request)
    }
}

final class ModelTroubleTests: XCTestCase {
    private func run(_ model: ShakyModel, phone: FakePhone = FakePhone(screen: Screens.home), _ request: String = "open Maps") async -> ([AgentStatus], TaskMetrics?) {
        let loop = AgentLoop(phone: phone, model: model, config: .init(settling: CountingSettling(), startsWhileSpeaking: false), clock: TestClock())
        let statuses = Log<AgentStatus>(), metrics = Log<TaskMetrics>()
        Task { for await status in loop.statuses { statuses.append(status) } }
        Task { for await report in loop.metrics { metrics.append(report) } }
        await loop.handle(utterance: request)
        await eventually("the task to end") { metrics.count == 1 && statuses.values.count > 2 && statuses.values.last == .listening }
        return (statuses.values, metrics.values.first)
    }

    func testAPassingFailureIsTriedAgainAndTheTaskIsFinished() async {
        for trouble in ModelTrouble.allCases where trouble.canPass {
            let model = ShakyModel([Trouble(trouble: trouble), Trouble(trouble: trouble)])
            model.inner.reply(.open(app: "Maps"), .done(summary: "Opened Maps"))
            let (statuses, report) = await run(model)
            XCTAssertEqual(report?.outcome, .done, "\(trouble)")
            XCTAssertEqual(report?.recoveries, 2)
            XCTAssertTrue(statuses.contains { $0.label == "Trying again" && $0.detail.contains(trouble.label) })
            XCTAssertFalse(statuses.contains { $0.phase == .error })
        }
    }

    func testAFailureThatWontPassSaysWhatItIsAtOnce() async {
        for trouble in ModelTrouble.allCases where !trouble.canPass {
            let model = ShakyModel([Trouble(trouble: trouble)])
            let (statuses, report) = await run(model)
            XCTAssertEqual(model.calls.count, 1, "\(trouble)")
            XCTAssertEqual(report?.recoveries, 0)
            let error = statuses.first { $0.phase == .error }
            XCTAssertEqual(error?.label, trouble.label)
            XCTAssertTrue(error?.detail.hasPrefix(trouble.advice) == true)
        }
    }

    func testGivesUpAfterThreeMoreTriesAndNeverSaysModelError() async {
        let model = ShakyModel(Array(repeating: Trouble(trouble: .tooSlow), count: 9))
        let (statuses, report) = await run(model)
        XCTAssertEqual(model.calls.count, 4)
        XCTAssertEqual(statuses.first { $0.phase == .error }?.label, "AI too slow")
        XCTAssertFalse(statuses.contains { $0.label.contains("Model Error") })
        guard case .failed(let reason)? = report?.outcome else { return XCTFail("should have failed") }
        XCTAssertTrue(reason.contains("took too long"))
    }

    func testALongWaitIsNotSatOut() async {
        let model = ShakyModel([Trouble(trouble: .tooMany, retryAfter: 600)])
        let (_, report) = await run(model)
        XCTAssertEqual(model.calls.count, 1)
        XCTAssertNotEqual(report?.outcome, .done)
    }

    /// The answer breaks off after its first step: that step stays done and isn't done twice.
    func testAnAnswerThatBreaksOffGoesOnFromThere() async {
        final class Breaking: ActionModel, @unchecked Sendable {
            let name = "breaking"
            let calls = Log<ModelRequest>()
            func actions(for request: ModelRequest) -> AsyncThrowingStream<ModelEvent, Error> {
                let first = calls.count == 0
                calls.append(request)
                return AsyncThrowingStream { out in
                    if first {
                        out.yield(.action(.open(app: "Maps")))
                        out.finish(throwing: Trouble(trouble: .offline))
                    } else {
                        out.yield(.action(.done(summary: "ok")))
                        out.finish()
                    }
                }
            }
        }
        let model = Breaking(), phone = FakePhone(screen: Screens.home)
        let loop = AgentLoop(phone: phone, model: model, config: .init(settling: CountingSettling(), startsWhileSpeaking: false), clock: TestClock())
        let metrics = Log<TaskMetrics>()
        Task { for await report in loop.metrics { metrics.append(report) } }
        await loop.handle(utterance: "open Maps")
        await eventually("the task to end") { metrics.count == 1 }
        XCTAssertEqual(metrics.values.first?.outcome, .done)
        XCTAssertEqual(phone.performed.values, [.open(app: "Maps")])
        XCTAssertEqual(model.calls.values.last?.history.map(\.action), [.open(app: "Maps")])
    }
}

final class ExperienceTests: XCTestCase {
    private func step(_ words: String?, _ app: String = "photos", didNothing: Bool = false) -> FinishedTask.Step { .init(app: app, words: words, didNothing: didNothing) }
    private var file: URL { FileManager.default.temporaryDirectory.appendingPathComponent("experience-\(UUID().uuidString).json") }

    func testAWayThatWorkedIsRememberedAfterARestart() async {
        let file = file
        let first = ExperienceStore(file: file)
        await first.learn(FinishedTask(instruction: "Open my last photo", steps: [step("open \"Photos\""), step("tap \"Library\""), step("tap \"Photo\"")]))
        let second = ExperienceStore(file: file)
        let notes = await second.recall("please open the last photo", app: "home")
        XCTAssertEqual(notes, ["This worked before for \"Open my last photo\": open \"Photos\", tap \"Library\", tap \"Photo\""])
        let other = await second.recall("set a timer for ten minutes", app: "home")
        XCTAssertEqual(other, [])
        await second.forgetEverything()
        let third = ExperienceStore(file: file)
        let nothing = await third.recipes
        XCTAssertEqual(nothing, [])
    }

    func testAShorterWayReplacesALongerOneAndFailuresCount() async {
        let store = ExperienceStore(file: nil)
        await store.learn(FinishedTask(instruction: "turn on dark mode", steps: [step("open \"Settings\""), step("swipe up"), step("tap \"Display\""), step("tap \"Dark\"")]))
        await store.learn(FinishedTask(instruction: "Turn on dark mode", steps: [step("open \"Settings\""), step("tap \"Display\""), step("tap \"Dark\"")]))
        var recipe = await store.recipes.first
        XCTAssertEqual(recipe?.steps.count, 3)
        XCTAssertEqual(recipe?.successes, 2)
        for _ in 0..<3 { await store.learn(FinishedTask(instruction: "turn on dark mode", steps: [step("open \"Settings\"")], failure: "Couldn't find Dark")) }
        recipe = await store.recipes.first
        XCTAssertEqual(recipe?.failures, 3)
        let notes = await store.recall("turn on dark mode", app: "home")
        XCTAssertEqual(notes, ["\"turn on dark mode\" failed before: Couldn't find Dark. Try another way."])
    }

    func testACorrectionTakesTheSuccessBack() async {
        let store = ExperienceStore(file: nil)
        await store.learn(FinishedTask(instruction: "open the story", steps: [step("open \"Snapchat\""), step("tap \"Stories\"")]))
        await store.learn(FinishedTask(instruction: "open the story\nno, Instagram", steps: [step("open \"Instagram\""), step("tap \"Story\"")]))
        let left = await store.recipes
        XCTAssertEqual(left, [])
    }

    func testATapThatDoesNothingTwiceIsWarnedAbout() async {
        let store = ExperienceStore(file: nil)
        for name in ["share this", "send the picture"] {
            await store.learn(FinishedTask(instruction: name, steps: [step("tap \"More\"", didNothing: true)], failure: "x"))
        }
        var notes = await store.recall("post it", app: "photos")
        XCTAssertEqual(notes, ["In this app, tap \"More\" did nothing before."])
        let elsewhere = await store.recall("post it", app: "maps")
        XCTAssertEqual(elsewhere, [])
        await store.learn(FinishedTask(instruction: "again", steps: [step("tap \"More\"")]))
        notes = await store.recall("post it", app: "photos")
        XCTAssertEqual(notes, [])
    }

    /// Through the loop: the second time, the AI is told what worked the first time.
    func testTheLoopTellsTheAIWhatWorkedAndKeepsNothingPrivate() async {
        let store = ExperienceStore(file: nil), phone = FakePhone(screen: Screens.maps), model = FakeModel()
        phone.react { action in if case .tap(element: 1) = action { return Screens.search }; return nil }
        model.reply(.open(app: "Maps"), .done(summary: "x"))
        model.reply(.tap(element: 1), .type(text: "my secret place"), .enter, .done(summary: "Found it"))
        model.reply(.done(summary: "ok"))
        let loop = AgentLoop(phone: phone, model: model, config: .init(correctionWindow: 0, settling: CountingSettling(), startsWhileSpeaking: false, tapGatherPause: 0),
                             clock: TestClock(), memory: store)
        let metrics = Log<TaskMetrics>()
        Task { for await report in loop.metrics { metrics.append(report) } }
        for (count, request) in ["open Maps", "find my secret place on the map", "find my secret place on the map"].enumerated() {
            await loop.handle(utterance: request)
            await eventually("task \(count)") { metrics.count == count + 1 }
        }
        XCTAssertEqual(model.requests.values.map(\.notes.count), [0, 0, 1])
        XCTAssertEqual(model.requests.values.last?.notes.first,
                       "This worked before for \"find my secret place on the map\": tap \"Search Maps\", type the text, enter")
    }

    func testKeysOfAPasscodeAreNeverKept() async {
        let store = ExperienceStore(file: nil), phone = FakePhone(screen: Screens.calculator), model = FakeModel()
        model.reply(.tap(element: 2), .tap(element: 3), .tap(element: 4), .done(summary: "x"))
        let loop = AgentLoop(phone: phone, model: model, config: .init(settling: CountingSettling(), startsWhileSpeaking: false, tapGatherPause: 0), clock: TestClock(), memory: store)
        let metrics = Log<TaskMetrics>()
        Task { for await report in loop.metrics { metrics.append(report) } }
        await loop.handle(utterance: "type my code")
        await eventually("the task") { metrics.count == 1 }
        let kept = await store.recipes
        XCTAssertEqual(kept, [])
    }
}
