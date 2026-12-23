// Added for YQcontrol (2026).

import XCTest
import StardiveProtocol
@testable import AgentLoop
@testable import GameBrains

/// A game without a single control the phone could list, as nearly all games are: a thing to reach, a
/// joystick, a button that has to be pressed many times, and a picture that never stands still.
private final class LittleGame: PhoneControl, @unchecked Sendable {
    private let lock = NSLock()
    private let clock: TestClock
    private(set) var hero = 40.0, coins = 0, lastTouch = 0, fullLooks = 0, quickLooks = 0, touches = 0
    private var frame = 0
    private var lastStop: Date?
    static let coinButton = (x: 220.0, y: 800.0)
    /// Like the newer helper: fingers go on by themselves. Then the hero walks as time passes.
    private let goesOn: Bool
    private var waiting: [(speed: Double, seconds: Double)] = [], walking: (speed: Double, since: Date, until: Date)?
    private(set) var stood = 0.0, letGos = 0, taps: [(Double, Double)] = [], drags: [Action] = []
    var board = false

    init(clock: TestClock, goesOn: Bool = false) {
        self.clock = clock
        self.goesOn = goesOn
    }

    var fingersGoOn: Bool { get async { goesOn } }

    func letGo() async { lock.withLock { letGos += 1; walk(); waiting = [] } }

    /// Moves the hero up to now, one stick after the other.
    private func walk() {
        let now = clock.now()
        while let current = walking {
            let end = min(now, current.until)
            hero = min(400, max(40, hero + current.speed * end.timeIntervalSince(current.since)))
            guard now >= current.until else { walking?.since = now; return }
            if waiting.isEmpty { walking = nil } else {
                let next = waiting.removeFirst()
                walking = (next.speed, current.until, current.until.addingTimeInterval(next.seconds))
            }
        }
    }

    private func screen() -> Observation {
        frame += 1
        walk()
        var rgb = [UInt8](repeating: 30, count: 440 * 956 * 3)
        func box(_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ c: UInt8) {
            for row in max(0, y)..<min(956, y + h) { for column in max(0, x)..<min(440, x + w) { for k in 0..<3 { rgb[(row * 440 + column) * 3 + k] = c } } }
        }
        if board {
            for row in 0..<6 { for column in 0..<6 { box(40 + column * 60 + 3, 320 + row * 60 + 3, 54, 54, UInt8(90 + (row * 7 + column * 5) % 9 * 18)) } }
        } else {
            box(Int(hero) - 20, 480, 40, 60, 230)
        }
        box(0, 200, 11 * min(coins, 40), 40, 200)
        // The clock at the very top changes all the time and must not count as an effect.
        box(180, 10, 80, 20, UInt8(frame % 2 * 200))
        return Observation(jpeg: Data(rgb), width: 440, height: 956, elements: [], appBundleID: "", capturedAt: clock.now())
    }

    func observe(includeImage: Bool) async throws -> Observation {
        lock.withLock {
            fullLooks += 1
            var seen = screen()
            seen.appBundleID = "game.app"
            return seen
        }
    }

    func glimpse() async throws -> Observation { lock.withLock { quickLooks += 1; return screen() } }

    func perform(_ action: Action, decidedFrom observation: Observation) async throws {
        lock.withLock {
            touches += 1
            if case .tapPoint(let x, let y) = action { taps.append((x, y)) }
            if case .drag = action { drags.append(action) }
            switch action {
            case .fingers(let paths, let seconds) where goesOn:
                walk()
                let speed = paths[0].toX > paths[0].fromX ? 10.0 : -10
                if walking == nil {
                    stood += lastStop.map { max(0, clock.now().timeIntervalSince($0)) } ?? 0
                    walking = (speed, clock.now(), clock.now().addingTimeInterval(seconds))
                } else {
                    waiting.append((speed, seconds))
                }
                lastStop = (walking?.until ?? clock.now()).addingTimeInterval(waiting.reduce(0) { $0 + $1.seconds })
            case .tapPoint(let x, let y) where abs(x - Self.coinButton.x) < 40 && abs(y - Self.coinButton.y) < 40: coins += 1
            case .fingers(let paths, let seconds):
                for path in paths where path.fromX < 220 { hero = min(400, max(40, hero + (path.toX > path.fromX ? 30 : path.toX < path.fromX ? -30 : 0) * seconds)) }
            default: break
            }
        }
    }
}

/// Decides from the request, like an AI, and takes its time.
private final class Gamer: ActionModel, @unchecked Sendable {
    let name = "gamer"
    let requests = Log<ModelRequest>()
    private let clock: TestClock
    private let decide: @Sendable (ModelRequest, Int) -> [Action]

    init(clock: TestClock, _ decide: @escaping @Sendable (ModelRequest, Int) -> [Action]) {
        self.clock = clock
        self.decide = decide
    }

    func actions(for request: ModelRequest) -> AsyncThrowingStream<ModelEvent, Error> {
        let index = requests.count
        requests.append(request)
        // Slower than the time after which a tap in an ordinary app is looked at again.
        clock.advance(by: 3)
        let actions = decide(request, index)
        return AsyncThrowingStream { out in
            for action in actions { out.yield(.action(action)) }
            out.finish()
        }
    }
}

final class GameModeTests: XCTestCase {
    private func play(_ game: LittleGame, _ gamer: Gamer, clock: TestClock, memory: (any AgentMemory)? = nil,
                      configure: (inout AgentLoopConfig) -> Void = { _ in }) -> (AgentLoop, Log<AgentStatus>, Log<TaskMetrics>) {
        var config = AgentLoopConfig(settling: CountingSettling(), startsWhileSpeaking: false, tapGatherPause: 0)
        config.picture = { BoardImage(width: 440, height: 956, rgb: [UInt8]($0)) }
        configure(&config)
        let loop = AgentLoop(phone: game, model: gamer, config: config, clock: clock, memory: memory)
        let statuses = Log<AgentStatus>(), metrics = Log<TaskMetrics>()
        Task { for await status in loop.statuses { statuses.append(status) } }
        Task { for await report in loop.metrics { metrics.append(report) } }
        return (loop, statuses, metrics)
    }

    private func wait(_ metrics: Log<TaskMetrics>, count: Int = 1) async {
        let end = Date().addingTimeInterval(120)
        while metrics.count < count, Date() < end { try? await Task.sleep(nanoseconds: 2_000_000) }
    }

    private let coin = Action.tapPoint(x: LittleGame.coinButton.x, y: LittleGame.coinButton.y)

    /// The three things that used to end every game: thirty looks, the same spot three times, and an AI
    /// that takes more than two seconds.
    func testPlaysOnFarBeyondTheLimitsOfOrdinaryApps() async throws {
        let clock = TestClock(), game = LittleGame(clock: clock), coin = coin
        let gamer = Gamer(clock: clock) { request, index in
            if request.game == nil { return [.play(.other(name: "Coin Tapper"))] }
            return game.coins >= 120 ? [.done(summary: "120 coins")] : [coin, coin]
        }
        let (loop, statuses, metrics) = play(game, gamer, clock: clock)
        await loop.handle(utterance: "play this until you have 120 coins")
        await wait(metrics)
        let report = try XCTUnwrap(metrics.values.first)
        print("MEASURED game mode: \(report.outcome), \(report.modelCalls) looks, \(report.actions) moves, quick looks \(game.quickLooks), full looks \(game.fullLooks)")
        XCTAssertEqual(report.outcome, .done)
        XCTAssertEqual(game.coins, 120)
        XCTAssertGreaterThan(report.modelCalls, 55)
        XCTAssertEqual(game.fullLooks, 1, "after the first look only pictures are taken")
        XCTAssertTrue(statuses.values.contains { $0.label == "Playing" && $0.detail.hasPrefix("Coin Tapper") })
        XCTAssertLessThanOrEqual(gamer.requests.values.map(\.history.count).max() ?? 99, 10)
    }

    func testTellsTheAIWhatItsMovesDid() async throws {
        let clock = TestClock(), game = LittleGame(clock: clock)
        let gamer = Gamer(clock: clock) { request, index in
            switch index {
            case 0: [.play(.other(name: "Walker"))]
            case 1: [.fingers([FingerPath(fromX: 100, fromY: 700, toX: 160, toY: 700)], seconds: 2)]
            case 2: [.tapPoint(x: 5, y: 500)]
            case 3: [.note("Pushing right walks")]
            default: [.done(summary: "ok")]
            }
        }
        let (loop, _, metrics) = play(game, gamer, clock: clock)
        await loop.handle(utterance: "play")
        await wait(metrics)
        let games = gamer.requests.values.map(\.game)
        XCTAssertNil(games[0])
        XCTAssertEqual(games[1]?.effect, "")
        XCTAssertTrue(games[2]?.effect.contains("change") == true && games[2]?.effect != "nothing changed", games[2]?.effect ?? "")
        XCTAssertEqual(games[3]?.effect, "nothing changed", "the clock at the top doesn't count")
        XCTAssertEqual(games[4]?.effect, "you made no move")
        XCTAssertEqual(games[4]?.notes, ["Pushing right walks"], "kept for this game even without a memory")
    }

    func testRemembersAGameTheNextTimeAndTellsGamesApart() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("games-\(UUID().uuidString).json")
        let clock = TestClock()
        let first = Gamer(clock: clock) { _, index in
            [[.play(.other(name: "Obby Tower"))], [.note("Red bricks kill"), .note("Jump at the edge")], [.done(summary: "x")]][min(index, 2)]
        }
        let (loop, _, metrics) = play(LittleGame(clock: clock), first, clock: clock, memory: ExperienceStore(file: file))
        await loop.handle(utterance: "play obby tower")
        await wait(metrics)

        // A new start of the app.
        let store = ExperienceStore(file: file)
        let second = Gamer(clock: clock) { _, index in [[.play(.other(name: "the Obby Tower"))], [.done(summary: "x")]][min(index, 1)] }
        let (again, _, results) = play(LittleGame(clock: clock), second, clock: clock, memory: store)
        await again.handle(utterance: "play obby tower")
        await wait(results)
        XCTAssertEqual(second.requests.values.last?.game?.notes, ["Red bricks kill", "Jump at the edge"])
        let other = await store.gameNotes("Candy Crush", app: "game.app")
        XCTAssertEqual(other, [])
        await store.keep("The red bricks kill", about: "Obby Tower", app: "game.app")
        let facts = await store.gameNotes("Obby Tower", app: "game.app")
        XCTAssertEqual(facts, ["Jump at the edge", "The red bricks kill"], "the same fact isn't kept twice")
    }

    /// While the AI thinks, the finger stays on the joystick, and the next push follows without a stop.
    func testKeepsWalkingWhileItThinks() async throws {
        for goesOn in [false, true] {
            let clock = TestClock(), game = LittleGame(clock: clock, goesOn: goesOn)
            let began = clock.now()
            let gamer = Gamer(clock: clock) { request, index in
                if request.game == nil { return [.play(.other(name: "Runner"))] }
                return index > 12 ? [.done(summary: "x")] : [.fingers([FingerPath(fromX: 100, fromY: 700, toX: index % 2 == 0 ? 160 : 40, toY: 700)], seconds: 4)]
            }
            let (loop, _, metrics) = play(game, gamer, clock: clock)
            await loop.handle(utterance: "run")
            await wait(metrics)
            XCTAssertEqual(gamer.requests.values.last?.game?.goesOn, goesOn)
            guard goesOn else { continue }
            print("MEASURED walking: \(Int(clock.now().timeIntervalSince(began))) s of play, stood still for \(String(format: "%.1f", game.stood)) s between \(gamer.requests.count) answers of 3 s each")
            XCTAssertLessThan(game.stood, 1.5)
            let letGos = game.letGos
            XCTAssertGreaterThan(letGos, 0, "whatever is still waiting is dropped at the end")
        }
    }

    /// Cells of a board are hit in the middle although the AI was some points off, and buttons are remembered.
    func testHitsCellsAndRemembersButtons() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("games-\(UUID().uuidString).json"), clock = TestClock(), game = LittleGame(clock: clock)
        game.board = true
        let gamer = Gamer(clock: clock) { _, index in
            switch index {
            case 0: [.play(.other(name: "Gem Swap"))]
            case 1: [.cell(column: 1, row: 1)]
            case 2: [.grid(GameGrid(area: ScreenArea(left: 48, top: 308, right: 392, bottom: 690), columns: 6, rows: 6)), .cell(column: 3, row: 5),
                     .moveCell(fromColumn: 1, fromRow: 1, toColumn: 2, toRow: 1), .control(GameControl(name: "hammer", x: 60, y: 860))]
            case 3: [.cell(column: 7, row: 1)]
            default: [.done(summary: "x")]
            }
        }
        let (loop, _, metrics) = play(game, gamer, clock: clock, memory: ExperienceStore(file: file))
        await loop.handle(utterance: "play gem swap")
        await wait(metrics)
        XCTAssertEqual(game.taps.count, 1)
        XCTAssertEqual(game.taps[0].0, 40 + 2.5 * 60, accuracy: 4)
        XCTAssertEqual(game.taps[0].1, 320 + 4.5 * 60, accuracy: 4)
        guard case .drag(let fromX, let fromY, let toX, let toY)? = game.drags.first else { return XCTFail("no drag") }
        for (got, wanted) in [(fromX, 70.0), (fromY, 350), (toX, 130), (toY, 350)] { XCTAssertEqual(got, wanted, accuracy: 4) }
        let requests = gamer.requests.values
        XCTAssertTrue(requests[2].history.last?.outcome.contains("write grid") == true)
        XCTAssertEqual(requests[3].game?.grid?.columns, 6)
        XCTAssertEqual(requests[3].game?.controls, [GameControl(name: "hammer", x: 60, y: 860)])
        XCTAssertTrue(requests[4].history.last?.outcome.contains("no such cell") == true)

        // On another day.
        let store = ExperienceStore(file: file)
        let known = await store.gameControls("gem swap", app: "game.app", width: 440, height: 956)
        XCTAssertEqual(known, [GameControl(name: "hammer", x: 60, y: 860)])
        let sideways = await store.gameControls("gem swap", app: "game.app", width: 956, height: 440)
        XCTAssertEqual(sideways, [], "places are for one shape of the screen")
        await store.keep(GameControl(name: "Hammer", x: 70, y: 861), width: 440, height: 956, about: "Gem Swap", app: "game.app")
        let moved = await store.gameControls("gem swap", app: "game.app", width: 440, height: 956)
        XCTAssertEqual(moved, [GameControl(name: "Hammer", x: 70, y: 861)])
    }

    /// Speaking changes the wish but not the game, and a stop is a stop.
    func testKeepsPlayingAfterAWordAndStopsAtOnce() async throws {
        let clock = TestClock(), game = LittleGame(clock: clock), coin = coin
        let gamer = Gamer(clock: clock) { request, _ in
            if request.game == nil { return [.play(.other(name: "Coins"))] }
            return request.instruction.contains("left") ? [.fingers([FingerPath(fromX: 100, fromY: 700, toX: 40, toY: 700)], seconds: 1)] : [coin]
        }
        let (loop, _, metrics) = play(game, gamer, clock: clock) { $0.maxGameLooks = 100_000 }
        await loop.handle(utterance: "play this")
        await eventually("some coins") { game.coins > 5 }
        await loop.handle(utterance: "now go left")
        await eventually("walking") { gamer.requests.values.last?.instruction.contains("left") == true && gamer.requests.values.last?.game?.name == "Coins" }
        await loop.handle(utterance: "stop")
        try? await Task.sleep(nanoseconds: 100_000_000)
        let touches = game.touches
        try? await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertEqual(game.touches, touches, "nothing is touched after a stop")
        XCTAssertTrue(metrics.values.allSatisfy { $0.outcome == .interrupted })
    }

    func testAsksBeforeItGoesOnForever() async throws {
        let clock = TestClock(manual: true), game = LittleGame(clock: clock), coin = coin
        let gamer = Gamer(clock: clock) { request, _ in
            if request.game == nil { return [.play(.other(name: "Coins"))] }
            return request.instruction.contains("yes") ? [.done(summary: "ok")] : [coin]
        }
        let (loop, statuses, _) = play(game, gamer, clock: clock) { $0.maxGameLooks = 8 }
        await loop.handle(utterance: "play this")
        let end = Date().addingTimeInterval(20)
        while statuses.values.last?.label != "Question", Date() < end {
            clock.advance(by: 0.5)
            try? await Task.sleep(nanoseconds: 1_000_000)
        }
        XCTAssertEqual(statuses.values.last?.detail, "I've been playing for a while. Shall I go on?")
        await loop.handle(utterance: "yes")
        await eventually("going on in the same game") { gamer.requests.values.last?.instruction.contains("yes") == true }
        XCTAssertEqual(gamer.requests.values.last?.game?.name, "Coins")
    }

    /// Boards that show up inside another game still get their engine.
    func testMeasuresHowMuchAPictureChanged() {
        let grey = BoardImage(width: 440, height: 956, rgb: [UInt8](repeating: 90, count: 440 * 956 * 3))!
        var changed = grey.rgb
        for y in 700..<760 { for x in 300..<360 { for k in 0..<3 { changed[(y * 440 + x) * 3 + k] = 250 } } }
        XCTAssertEqual(PictureChange.describe(grey, grey), "nothing changed")
        XCTAssertEqual(PictureChange.describe(grey, BoardImage(width: 440, height: 956, rgb: changed)!), "a small change, at the bottom right")
        XCTAssertEqual(PictureChange.describe(grey, BoardImage(width: 440, height: 956, rgb: [UInt8](repeating: 250, count: 440 * 956 * 3))!), "nearly the whole picture changed")
    }
}
