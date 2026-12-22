// Added for YQcontrol (2026).

import XCTest
import StardiveProtocol
@testable import AgentLoop

/// Stopping and carrying on by voice, questions to the user, loops, waits and closing everything.
final class CarryingOnTests: XCTestCase {
    private func harness(screen: Observation = Screens.home) -> Harness {
        Harness(screen: screen, manualClock: true) { $0.pausesForSpeech = true }
    }

    /// Lets time pass until something has happened.
    private func pass(_ h: Harness, until what: String, _ condition: @escaping @Sendable () -> Bool) async {
        await eventually("\(what); statuses: \(h.statusLines)") {
            if condition() { return true }
            h.clock.advance(by: 1)
            return false
        }
    }

    private func looping(_ h: Harness, _ what: String = "the loop") async {
        await h.status(what) { $0.label == "Looping" && $0.until != nil }
    }

    // MARK: Stopping

    func testAStopAndTheNextTaskInOneBreath() async {
        let h = harness()
        h.model.reply(steps: [.stayOpen])
        h.model.reply(.open(app: "Safari"), .done(summary: "Opened Safari"))

        await h.say("open Maps")
        await eventually("the model to be asked") { h.model.requests.count == 1 }
        await h.hear("no stop")
        await eventually("the request to be cancelled") { h.model.cancelledCalls.values == [0] }
        await h.say("No, stop. Open Safari and find coffee")
        await h.status("done") { $0.phase == .done && $0.label == "Done" }

        XCTAssertEqual(h.instructions, ["open Maps", "Open Safari and find coffee"])
        XCTAssertEqual(h.model.requests.values[1].history, [])
    }

    func testContinueGoesBackToWhatWasStopped() async {
        let h = harness(screen: Screens.calculator)
        h.model.reply(steps: [.emit(.tap(element: 2)), .stayOpen])
        h.model.reply(.tap(element: 3), .done(summary: "Pressed them"))

        await h.say("press seven eight")
        await eventually("the first tap") { h.phone.performed.count == 1 }
        await h.say("stop")
        await pass(h, until: "listening") { h.statuses.values.last == .listening }
        await h.say("continue")
        await h.status("done") { $0.label == "Done" }

        XCTAssertEqual(h.instructions, ["press seven eight", "press seven eight"])
        XCTAssertEqual(h.model.requests.values[1].history, [CompletedStep(action: .tap(element: 2), target: "7")])
        XCTAssertEqual(h.phone.performed.values, [.tap(element: 2), .tap(element: 3)])
    }

    func testACorrectionAfterAStopTakesTheTaskUpAgain() async {
        let h = harness()
        h.model.reply(steps: [.emit(.open(app: "WhatsApp")), .stayOpen])
        h.model.reply(.open(app: "Instagram"), .done(summary: "Opened the story"))

        await h.say("open the story")
        await eventually("the wrong app") { h.phone.performed.count == 1 }
        await h.say("stop")
        await h.say("no, Instagram")
        await h.status("done") { $0.label == "Done" }

        XCTAssertEqual(h.instructions.last, "open the story\nno, Instagram")
        XCTAssertEqual(h.model.requests.values.last?.continuesTask, true)
    }

    func testTheVolumeLeavesAPausedTaskAsItWas() async {
        let h = harness(screen: Screens.calculator)
        h.model.reply(steps: [.emit(.tap(element: 2)), .stayOpen])
        h.model.reply(.tap(element: 3), .done(summary: "Pressed them"))

        await h.say("press seven eight")
        await eventually("the first tap") { h.phone.performed.count == 1 }
        await h.hear("volume")
        await h.say("volume up")
        await pass(h, until: "done") { h.statuses.values.contains { $0.label == "Done" } }

        XCTAssertEqual(h.phone.performed.values, [.tap(element: 2), .volume(.up, steps: 2), .tap(element: 3)])
        XCTAssertEqual(h.instructions, ["press seven eight", "press seven eight"])
    }

    // MARK: Questions

    func testAnAnswerLetsTheTaskGoOn() async {
        let h = harness()
        h.model.reply(.ask(question: "Which app: Instagram or WhatsApp?"))
        h.model.reply(.open(app: "Instagram"), .done(summary: "Opened the story"))

        await h.say("open the story")
        await h.status("the question") { $0 == .asking("Which app: Instagram or WhatsApp?") && $0.isForUser }
        h.clock.advance(by: 20)
        await h.hear("Instagram")
        await h.say("Instagram")
        await h.status("done") { $0.label == "Done" }

        XCTAssertEqual(h.instructions, [
            "open the story",
            "open the story\n(You asked: Which app: Instagram or WhatsApp? The answer follows.)\nInstagram",
        ])
        XCTAssertEqual(h.model.requests.values.map(\.continuesTask), [false, true])
        XCTAssertEqual(h.metrics.values.first?.waitsForAnswer, true)
        XCTAssertEqual(h.phone.performed.values, [.open(app: "Instagram")])
    }

    func testAQuestionNobodyAnswersIsDropped() async {
        let h = harness()
        h.model.reply(.ask(question: "Which app?"))
        h.model.reply(.done(summary: "ok"))

        await h.say("open the story")
        await h.status("the question") { $0.label == "Question" }
        await pass(h, until: "listening") { h.statuses.values.last == .listening }
        h.clock.advance(by: 30)
        await h.say("open Safari")
        await h.status("done") { $0.label == "Done" }
        XCTAssertEqual(h.instructions.last, "open Safari")
    }

    // MARK: Loops

    func testALoopCountsDownRepeatsAndCanBeHeld() async {
        let h = harness()
        await h.say("Every 10 seconds scroll to another video")
        await looping(h)
        await h.clock.advanceSleeper(by: 9)
        XCTAssertEqual(h.phone.performed.count, 0, "not before the ten seconds are over")
        await h.clock.advanceSleeper(by: 1)
        await eventually("the first round") { h.phone.performed.count == 1 }
        await h.status("the count") { $0.detail.hasSuffix("1 done") && $0.until != nil }
        await pass(h, until: "three rounds") { h.phone.performed.count >= 3 }

        await h.hear("stop")
        await h.status("the hold") { $0 == .paused(hearing: "stop") }
        let rounds = h.phone.performed.count
        XCTAssertEqual(h.phone.performed.values, Array(repeating: .flick(.up), count: rounds))
        await h.say("Stop and scroll back up")
        await h.status("listening") { $0 == .listening }
        XCTAssertEqual(h.phone.performed.values.last, .flick(.down))

        for _ in 0..<30 { h.clock.advance(by: 10); await Task.yield() }
        XCTAssertEqual(h.phone.performed.count, rounds + 1, "held until it is asked for")

        await h.say("Return to the loop")
        await looping(h, "the loop again")
        await pass(h, until: "another round") { h.phone.performed.count >= rounds + 2 }
        XCTAssertEqual(h.phone.performed.values.last, .flick(.up))
        XCTAssertEqual(h.model.requests.count, 0, "a loop of swipes costs nothing")
        await h.loop.stop()
    }

    func testALoopTakesNoNoticeOfTheVideo() async {
        let h = harness()
        await h.say("every 10 seconds scroll to the next video")
        await looping(h)
        let before = h.statuses.count
        await h.hear("welcome back to my channel")
        await h.hear("\u{2026}")
        await h.say("Welcome back to my channel.")
        XCTAssertEqual(h.statuses.count, before)
        await pass(h, until: "a round") { h.phone.performed.count >= 1 }
        XCTAssertEqual(h.model.requests.count, 0)
        await h.loop.stop()
    }

    func testALoopGoesOnAfterAnotherRequest() async {
        let h = harness()
        h.model.reply(.tap(element: 1), .done(summary: "Liked it"))
        await h.say("every 10 seconds scroll to the next video")
        await looping(h)
        await h.hear("like this")
        await h.say("like this video")
        await h.status("done") { $0.label == "Done" }
        await pass(h, until: "a round") { h.phone.performed.values.contains(.flick(.up)) }
        XCTAssertEqual(h.instructions, ["like this video"])
        XCTAssertEqual(h.phone.performed.values.first, .tap(element: 1))
        await h.loop.stop()
    }

    func testALoopWhoseTaskTakesTheModel() async {
        let h = harness()
        for _ in 0..<20 { h.model.reply(.tap(element: 1), .done(summary: "Checked")) }
        await h.say("every 5 seconds check the map")
        await looping(h)
        await pass(h, until: "two rounds") { h.model.requests.count >= 2 }
        await h.loop.stop()
        XCTAssertEqual(Set(h.instructions), ["check the map"])
        XCTAssertTrue(h.model.requests.values.allSatisfy { $0.history.isEmpty }, "each round starts afresh")
    }

    func testTheModelCanStartALoop() async {
        let h = harness()
        h.model.reply(.open(app: "TikTok"), .repeatEvery(seconds: 10, task: "scroll to the next video"))
        await h.say("open TikTok and every 10 seconds scroll to the next video")
        await looping(h)
        await pass(h, until: "a round") { h.phone.performed.count >= 2 }
        XCTAssertEqual(Array(h.phone.performed.values.prefix(2)), [.open(app: "TikTok"), .flick(.up)])
        XCTAssertEqual(h.metrics.values.map(\.outcome), [.done])
        await h.loop.stop()
    }

    // MARK: Other sound

    func testATaskTakesNoNoticeOfWhatAVideoSays() async {
        let h = harness(screen: Screens.calculator)
        h.model.reply(steps: [.emit(.tap(element: 2)), .stayOpen])
        h.model.reply(.done(summary: "Pressed them"))
        await h.say("press seven eight")
        await eventually("the first tap") { h.phone.performed.count == 1 }
        let before = h.statuses.count
        for talk in ["\u{2026}", "so this is my morning routine"] { await h.loop.handle(partial: talk, overOtherSound: true) }
        await h.loop.handle(utterance: "So this is my morning routine.", overOtherSound: true)
        XCTAssertEqual(h.statuses.count, before)
        XCTAssertEqual(h.model.requests.count, 1)

        // "Stop" is heard all the same, and so is everything once the other sound has ended.
        await h.loop.handle(partial: "stop", overOtherSound: true)
        await h.status("paused") { $0 == .paused(hearing: "stop") }
        await h.loop.handle(utterance: "Shop.", overOtherSound: true)
        await h.status("done") { $0.label == "Done" }
        XCTAssertEqual(h.instructions, ["press seven eight", "press seven eight"], "it was no stop after all")
    }

    // MARK: Waits, and closing everything

    func testAWaitShowsWhenItEnds() async {
        let h = Harness(screen: Screens.maps)
        h.model.reply(.wait(seconds: 10), .tap(element: 2), .done(summary: "Took the photo"))
        await h.say("take a shot in 10 seconds")
        await h.backToListening()
        XCTAssertEqual(h.phone.performed.values, [.wait(seconds: 10), .tap(element: 2)])
        let wait = h.statuses.values.first { $0.label == "Waiting" }
        XCTAssertNotNil(wait?.until)
    }

    func testClosingEverythingIsLeftToTheApp() async {
        for (words, asked) in [("remove all the background apps", AgentRequest.closeApps), ("turn yourself off", .turnOff)] {
            let h = harness()
            let requests = Log<AgentRequest>()
            let reader = Task { for await request in h.loop.requests { requests.append(request) } }
            await h.say(words)
            await eventually("the request") { requests.values == [asked] }
            XCTAssertEqual(h.phone.performed.count, 0)
            reader.cancel()
        }
        let h = harness()
        h.model.reply(.home, .closeApps)
        let requests = Log<AgentRequest>()
        let reader = Task { for await request in h.loop.requests { requests.append(request) } }
        await h.say("go home and then close everything that is open")
        await pass(h, until: "the request") { requests.values == [.closeApps] }
        XCTAssertEqual(h.phone.performed.values, [.home])
        reader.cancel()
    }
}
