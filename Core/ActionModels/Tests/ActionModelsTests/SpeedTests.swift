// Added for YQcontrol (2026).

import XCTest
import StardiveProtocol
@testable import ActionModels

/// Commands answered without a model, and the second model joining a slow first one.
final class SpeedTests: XCTestCase {
    private let timing = ModelTiming(firstTokenMs: 1, firstActionMs: 2, totalMs: 3)
    private var firstReply: [ModelEvent] { [.action(.tap(element: 1)), .finished(timing)] }
    private var secondReply: [ModelEvent] { [.action(.tap(element: 2)), .finished(timing)] }

    private func request(_ instruction: String, app: String = "com.apple.springboard", labels: [String] = [],
                         history: [CompletedStep] = []) -> ModelRequest {
        let elements = labels.enumerated().map { index, label in
            ScreenElement(index: index + 1, kind: "Button", label: label, identifier: "", x: 0, y: 0, width: 44, height: 44)
        }
        let screen = Observation(jpeg: nil, width: 440, height: 956, elements: elements, appBundleID: app)
        return ModelRequest(instruction: instruction, observation: screen, history: history)
    }

    private func collect(_ model: any ActionModel, _ request: ModelRequest) async throws -> [ModelEvent] {
        var events: [ModelEvent] = []
        for try await event in model.actions(for: request) { events.append(event) }
        return events
    }

    private func actions(_ events: [ModelEvent]) -> [Action] {
        events.compactMap { event -> Action? in
            guard case .action(let action) = event else { return nil }
            return action
        }
    }

    // MARK: Without a model

    func testOpeningAnAppAsksNoModel() async throws {
        let inner = FakeModel(.events(secondReply))
        let model = InstantActionModel(inner)
        for (words, app) in [("Open Calculator.", "Calculator"), ("please open the voice memos app", "Voice Memos"),
                             ("Can you open up YouTube", "YouTube"), ("launch what's app", "WhatsApp"),
                             ("play music\nopen Maps", "Maps")] {
            let found = actions(try await collect(model, request(words)))
            XCTAssertEqual(found, [.open(app: app), .done(summary: "Opened \(app)")], words)
        }
        XCTAssertEqual(inner.calls, 0)
    }

    func testOpeningAnAppInArabicAsksNoModel() async throws {
        let model = InstantActionModel(FakeModel(.events(secondReply)))
        for (words, app) in [("افتح الكاميرا", "Camera"), ("افتح انستغرام", "Instagram"), ("افتح تيك توك", "TikTok"), ("ممكن تطبيق الإعدادات", ""),
                             ("افتح الإعدادات", "Settings"), ("افتح واتس اب", "WhatsApp")] {
            let found = actions(try await collect(model, request(words)))
            XCTAssertEqual(found.first, app.isEmpty ? .tap(element: 2) : .open(app: app), words)
        }
    }

    func testAnAnswerIsAPartOfItsTask() async throws {
        let model = InstantActionModel(FakeModel(.events(secondReply)))
        var answered = request("open the story\n(You asked: Which app? The answer follows.)\nopen Instagram")
        answered.continuesTask = true
        let events = try await collect(model, answered)
        XCTAssertEqual(events, secondReply, "the rest of the task is still to be done")
    }

    func testEverythingElseGoesToTheModel() async throws {
        let inner = FakeModel(.events(secondReply))
        let model = InstantActionModel(inner)
        let sentences = ["open Maps and find coffee", "open the door", "open", "open home", "tap Camera", "close Safari", "open a new note"]
        for words in sentences {
            let events = try await collect(model, request(words))
            XCTAssertEqual(events, secondReply, words)
        }
        XCTAssertEqual(inner.calls, sentences.count)
    }

    func testAControlOfThatNameOnScreenIsForTheModelToDecide() async throws {
        let model = InstantActionModel(FakeModel(.events(secondReply)))
        let inApp = try await collect(model, request("open settings", app: "com.example.chat", labels: ["Back", "Settings"]))
        XCTAssertEqual(inApp, secondReply)
        let elsewhere = actions(try await collect(model, request("open settings", app: "com.example.chat", labels: ["Back"])))
        XCTAssertEqual(elsewhere.first, .open(app: "Settings"))
        let home = actions(try await collect(model, request("open settings", labels: ["Settings"])))
        XCTAssertEqual(home.first, .open(app: "Settings"))
    }

    func testAnAppThatWasJustOpenedIsNotOpenedAgain() async throws {
        let step = CompletedStep(action: .open(app: "Maps"))
        let events = try await collect(InstantActionModel(FakeModel(.hang)), request("open Maps", history: [step]))
        XCTAssertEqual(actions(events), [.done(summary: "Opened Maps")])
    }

    // MARK: Two models

    private func pair(_ first: FakeModel, _ second: FakeModel, delay: TimeInterval) -> FallbackActionModel {
        FallbackActionModel(primary: first, secondary: second, hedgeDelay: delay)
    }

    func testAQuickFirstModelIsNotJoined() async throws {
        let second = FakeModel(.events(secondReply))
        let events = try await collect(pair(FakeModel(.events(firstReply)), second, delay: 5), request("x"))
        XCTAssertEqual(events, firstReply)
        XCTAssertEqual(second.calls, 0)
    }

    func testASilentFirstModelIsJoinedAndThenDropped() async throws {
        let dropped = expectation(description: "the first model's request ended")
        let first = FakeModel(.hang, onTermination: { dropped.fulfill() })
        let events = try await collect(pair(first, FakeModel(.events(secondReply)), delay: 0.05), request("x"))
        XCTAssertEqual(events, secondReply)
        await fulfillment(of: [dropped], timeout: 5)
    }

    func testAFailedFirstModelIsReplacedWithoutWaiting() async throws {
        let first = FakeModel(.fail([], ActionModelError.network("offline")))
        let started = ContinuousClock.now
        let events = try await collect(pair(first, FakeModel(.events(secondReply)), delay: 30), request("x"))
        XCTAssertEqual(events, secondReply)
        XCTAssertLessThan(ContinuousClock.now - started, .seconds(5))
    }

    func testAFailedSecondModelLeavesTheFirstToAnswer() async {
        let first = FakeModel(.hang)
        let second = FakeModel(.fail([], ActionModelError.network("offline")))
        let model = pair(first, second, delay: 0.02)
        let asked = request("x")
        let consumer = Task { () -> Bool in
            do { for try await _ in model.actions(for: asked) {} } catch { return error is ActionModelError }
            return false
        }
        try? await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(second.calls, 1)
        consumer.cancel()
        let failed = await consumer.value
        XCTAssertFalse(failed, "the second model's failure ended the request while the first was still working")
    }

    func testBothFailingAndAFailureAfterAnActionAreReported() async {
        let offline = ActionModelError.network("offline"), lost = ActionModelError.network("lost")
        for (first, second, expected) in [
            (FakeModel(.fail([], offline)), FakeModel(.fail([], lost)), lost),
            (FakeModel(.fail([.action(.tap(element: 1))], offline)), FakeModel(.events(secondReply)), offline),
        ] {
            do {
                _ = try await collect(pair(first, second, delay: 1), request("x"))
                XCTFail("expected \(expected)")
            } catch {
                XCTAssertEqual(error as? ActionModelError, expected)
            }
        }
    }
}
