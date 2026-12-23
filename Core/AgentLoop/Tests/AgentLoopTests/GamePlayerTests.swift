// Added for YQcontrol (2026).

import XCTest
import StardiveProtocol
@testable import AgentLoop
@testable import GameBrains

/// Draws simple screens as raw pixels, in place of a JPEG.
private struct Canvas {
    static let width = 440, height = 956
    var rgb = [UInt8](repeating: 40, count: 440 * 956 * 3)

    mutating func dot(_ x: Int, _ y: Int, _ c: (UInt8, UInt8, UInt8)) {
        guard x >= 0, y >= 0, x < Self.width, y < Self.height else { return }
        let i = (y * Self.width + x) * 3
        rgb[i] = c.0; rgb[i + 1] = c.1; rgb[i + 2] = c.2
    }
    mutating func box(_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ c: (UInt8, UInt8, UInt8)) {
        for row in y..<(y + h) { for column in x..<(x + w) { dot(column, row, c) } }
    }
    mutating func disc(_ x: Double, _ y: Double, _ radius: Double, _ c: (UInt8, UInt8, UInt8), hole: Double = 0) {
        for row in Int(y - radius)...Int(y + radius) {
            for column in Int(x - radius)...Int(x + radius) {
                let away = ((Double(column) - x) * (Double(column) - x) + (Double(row) - y) * (Double(row) - y)).squareRoot()
                if away <= radius, away >= hole { dot(column, row, c) }
            }
        }
    }
    mutating func cross(_ x: Double, _ y: Double, _ reach: Double, _ c: (UInt8, UInt8, UInt8)) {
        for step in stride(from: -reach, through: reach, by: 0.5) {
            box(Int(x + step) - 3, Int(y + step) - 3, 6, 6, c)
            box(Int(x + step) - 3, Int(y - step) - 3, 6, 6, c)
        }
    }

    static let picture: @Sendable (Data) -> BoardImage? = { BoardImage(width: width, height: height, rgb: [UInt8]($0)) }
}

/// A chess app with a computer opponent that moves at random. It draws real pieces and marks the last
/// move. Some touches get lost, as on a real phone.
private final class ChessApp: PhoneControl, @unchecked Sendable {
    private let lock = NSLock()
    private(set) var position: ChessPosition
    private let player: Side
    private var random = Seeded(seed: 11)
    private var selected: Int?
    private var waitingToBecome: (Int, Int)?
    private var looksUntilReply = 0
    private(set) var touches = 0, lost = 0, illegal = 0, promotions = 0, replies = 0
    private var last: [Int] = []
    private let marksMoves: Bool
    /// Another position that is suddenly on the board after this many replies.
    private var surprise: (after: Int, position: ChessPosition)?
    var covered = false, isFrozen = false
    let top = 230, cell = 55

    init(player: Side, from position: ChessPosition = .start, firstReplyAfter looks: Int = 2, marksMoves: Bool = true, surprise: (after: Int, position: ChessPosition)? = nil) {
        self.player = player
        self.position = position
        self.marksMoves = marksMoves
        self.surprise = surprise
        if position.toMove != player { looksUntilReply = looks }
    }

    private func screen() -> Observation {
        var canvas = Canvas()
        for spot in 0..<64 {
            let row = spot / 8, column = spot % 8
            let square = player == .black ? row * 8 + 7 - column : (7 - row) * 8 + column
            let marked = square == selected || marksMoves && last.contains(square)
            let light: (UInt8, UInt8, UInt8) = marked ? (245, 246, 130) : (235, 236, 208), dark: (UInt8, UInt8, UInt8) = marked ? (185, 202, 67) : (119, 149, 86)
            canvas.box(column * cell, top + row * cell, cell, cell, (row + column) % 2 == 0 ? light : dark)
            guard let piece = position.board[square], let picture = PieceSprites.pictures[piece] else { continue }
            for (index, tone) in picture.enumerated() where tone > 0 {
                let grey: UInt8 = [0, 22, 130, 248][Int(tone)]
                canvas.dot(column * cell + index % 55, top + row * cell + index / 55, (grey, grey, grey))
            }
        }
        if covered { canvas.box(30, 250, 380, 400, (250, 250, 250)) }
        return Observation(jpeg: Data(canvas.rgb), width: 440, height: 956, elements: [], appBundleID: "chess")
    }

    func observe(includeImage: Bool) async throws -> Observation { try await glimpse() }

    func glimpse() async throws -> Observation {
        lock.withLock {
            if looksUntilReply > 0 {
                looksUntilReply -= 1
                if looksUntilReply == 0, let move = position.legalMoves.randomElement(using: &random), let next = position.after(move) {
                    position = next
                    mark(move)
                    replies += 1
                    if let other = surprise, replies == other.after {
                        position = other.position
                        last = []
                        surprise = nil
                    }
                }
            }
            return screen()
        }
    }

    func perform(_ action: Action, decidedFrom observation: Observation) async throws {
        lock.withLock {
            switch action {
            case .tapPoint(let x, let y): touch(x, y)
            case .drag(let fromX, let fromY, let toX, let toY):
                selected = nil
                touch(fromX, fromY)
                touch(toX, toY)
            default: break
            }
        }
    }

    private func touch(_ x: Double, _ y: Double) {
        touches += 1
        if isFrozen { return }
        if Int.random(in: 0..<20, using: &random) == 0 { lost += 1; return }
        let column = Int(x) / cell, row = (Int(y) - top) / cell
        guard (0..<8).contains(column), (0..<8).contains(row), position.toMove == player else { return }
        let square = player == .black ? row * 8 + 7 - column : (7 - row) * 8 + column
        if let (from, to) = waitingToBecome {
            waitingToBecome = nil
            if square == to { promotions += 1; play("\(ChessPosition.name(of: from))\(ChessPosition.name(of: to))q") }
            return
        }
        if position.sides[square] == player { selected = square; return }
        guard let from = selected else { return }
        selected = nil
        let move = "\(ChessPosition.name(of: from))\(ChessPosition.name(of: square))"
        if position.legalMoves.contains(move + "q") { waitingToBecome = (from, square); return }
        guard position.legalMoves.contains(move) else { illegal += 1; return }
        play(move)
    }

    private func play(_ move: String) {
        guard let next = position.after(move) else { return }
        position = next
        mark(move)
        if next.ending == nil { looksUntilReply = Int.random(in: 1...4, using: &random) }
    }
}

extension ChessApp {
    fileprivate func mark(_ move: String) {
        last = [move.prefix(2), move.dropFirst(2).prefix(2)].compactMap { ChessPosition.square(named: $0) }
    }
}

/// Tic-tac-toe or Connect Four against an opponent that moves at random.
private final class CellApp: PhoneControl, @unchecked Sendable {
    private let lock = NSLock()
    private(set) var cells: [Owner?]
    private let columns: Int, rows: Int
    private var random = Seeded(seed: 21)
    private var looksUntilReply = 0
    let area: ScreenArea

    init(columns: Int, rows: Int, cells: [Owner?]? = nil) {
        self.columns = columns
        self.rows = rows
        self.cells = cells ?? Array(repeating: nil, count: columns * rows)
        area = columns == 3 ? ScreenArea(left: 40, top: 300, right: 400, bottom: 660) : ScreenArea(left: 10, top: 300, right: 430, bottom: 660)
    }

    var text: String { cells.map { $0 == .me ? "M" : $0 == .them ? "T" : "." }.joined() }
    var winner: Owner? { columns == 3 ? TicTacToe(cells: cells).winner : ConnectFour(cells: cells).winner }
    private var width: Double { (area.right - area.left) / Double(columns) }
    private var height: Double { (area.bottom - area.top) / Double(rows) }

    func observe(includeImage: Bool) async throws -> Observation { try await glimpse() }

    func glimpse() async throws -> Observation {
        lock.withLock {
            if looksUntilReply > 0 {
                looksUntilReply -= 1
                if looksUntilReply == 0, let cell = open().randomElement(using: &random) { cells[cell] = .them }
            }
            var canvas = Canvas()
            if columns == 7 { canvas.box(10, 300, 420, 360, (30, 80, 200)) }
            for cell in cells.indices {
                let x = area.left + (Double(cell % columns) + 0.5) * width, y = area.top + (Double(cell / columns) + 0.5) * height
                if columns == 3 {
                    canvas.box(Int(x - width / 2), Int(y - height / 2), Int(width) - 3, Int(height) - 3, (70, 70, 80))
                    if cells[cell] == .me { canvas.cross(x, y, 34, (240, 240, 240)) }
                    if cells[cell] == .them { canvas.disc(x, y, 38, (240, 200, 60), hole: 30) }
                } else {
                    canvas.disc(x, y, 24, cells[cell] == .me ? (220, 40, 40) : cells[cell] == .them ? (240, 210, 40) : (15, 35, 90))
                }
            }
            return Observation(jpeg: Data(canvas.rgb), width: 440, height: 956, elements: [], appBundleID: "cells")
        }
    }

    private func open() -> [Int] {
        columns == 3 ? cells.indices.filter { cells[$0] == nil } : (0..<7).compactMap { ConnectFour(cells: cells).landing(in: $0) }
    }

    func perform(_ action: Action, decidedFrom observation: Observation) async throws {
        guard case .tapPoint(let x, let y) = action else { return }
        lock.withLock {
            let column = Int((x - area.left) / width), row = Int((y - area.top) / height)
            guard (0..<columns).contains(column), (0..<rows).contains(row), looksUntilReply == 0, winner == nil else { return }
            let cell = columns == 3 ? row * 3 + column : ConnectFour(cells: cells).landing(in: column) ?? 0
            guard cells[cell] == nil else { return }
            cells[cell] = .me
            if winner == nil, cells.contains(nil) { looksUntilReply = 2 }
        }
    }
}

private struct Seeded: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed &* 0x9E37_79B9_7F4A_7C15 | 1 }
    mutating func next() -> UInt64 {
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        return state
    }
}

final class GamePlayerTests: XCTestCase {
    private func loop(_ phone: any PhoneControl, _ model: FakeModel) -> (AgentLoop, Log<AgentStatus>, Log<TaskMetrics>) {
        var config = AgentLoopConfig(settling: CountingSettling(), startsWhileSpeaking: false)
        config.gameThinking = 0.05
        config.picture = Canvas.picture
        let loop = AgentLoop(phone: phone, model: model, config: config, clock: TestClock())
        let statuses = Log<AgentStatus>(), metrics = Log<TaskMetrics>()
        Task { for await status in loop.statuses { statuses.append(status) } }
        Task { for await report in loop.metrics { metrics.append(report) } }
        return (loop, statuses, metrics)
    }

    private func finish(_ metrics: Log<TaskMetrics>, within seconds: Double = 240) async {
        let end = Date().addingTimeInterval(seconds)
        while metrics.count == 0, Date() < end { try? await Task.sleep(nanoseconds: 5_000_000) }
    }

    /// Whole games, from the spoken request to checkmate, through nothing but pictures and touches.
    func testPlaysWholeChessGamesByLookingAndTapping() async throws {
        for side in [Side.white, .black] {
            let app = ChessApp(player: side), model = FakeModel()
            model.reply(.play(.chess(asWhite: side == .white, position: "")))
            let (loop, statuses, metrics) = loop(app, model)
            await loop.handle(utterance: "play chess against the computer")
            await finish(metrics)
            let report = try XCTUnwrap(metrics.values.first)
            print("MEASURED chess as \(side): \(report.outcome), my moves \(report.actions), touches \(app.touches), lost touches \(app.lost), illegal tries \(app.illegal), promotions \(app.promotions), AI calls \(report.modelCalls)")
            XCTAssertEqual(report.outcome, .done)
            XCTAssertEqual(app.position.ending, .checkmate(winner: side))
            XCTAssertEqual(model.requests.count, 1, "the AI is asked once for the whole game")
            XCTAssertEqual(app.illegal, 0)
            XCTAssertTrue(statuses.values.contains { $0.isForUser && $0.detail == "Checkmate. I won." })
        }
    }

    func testBringsAPawnHome() async throws {
        let app = ChessApp(player: .white, from: try XCTUnwrap(ChessPosition(fen: "8/P7/8/8/8/5k2/8/7K w - - 0 1"))), model = FakeModel()
        model.reply(.play(.chess(asWhite: true, position: "8/P7/8/8/8/5k2/8/7K w - - 0 1")))
        let (loop, _, metrics) = loop(app, model)
        await loop.handle(utterance: "finish this game")
        await finish(metrics)
        XCTAssertEqual(app.promotions, 1)
        XCTAssertEqual(app.position.ending, .checkmate(winner: .white))
    }

    /// What failed on the phone: a game that is under way, and an AI that can't describe the board.
    func testTakesOverInTheMiddleOfAnyGameByItself() async throws {
        let middle = "r1bq1rk1/pp2bppp/2n1pn2/2pp4/3P1B2/2PBPN2/PP1N1PPP/R2QK2R w KQ - 0 8", end = "8/5pk1/R5p1/7p/7P/1r4P1/5PK1/8 b - - 0 40"
        let cases: [(String, String, Side, Action, Int, Bool)] = [
            ("white, middle", middle, .white, .play(.chess(asWhite: nil, position: "")), 2, true),
            ("black, the other side to move", middle, .black, .play(.chess(asWhite: nil, position: "")), 2, true),
            ("black, nothing marked, a slow opponent", middle, .black, .play(.chess(asWhite: nil, position: "")), 30, false),
            ("black, an ending", end, .black, .play(.chess(asWhite: nil, position: "")), 2, false),
            ("black, three pieces left, and nobody says which side", "8/8/8/8/5K2/8/p7/7k b - - 0 60", .black, .play(.chess(asWhite: nil, position: "")), 2, false),
            ("black, and the AI says white", end, .black, .play(.chess(asWhite: true, position: "")), 2, true),
            ("white, and the AI says black and tells nonsense", middle, .white, .play(.chess(asWhite: false, position: "8/8/4k3/8/8/8/4K3/8 w - - 0 1")), 2, true),
        ]
        for (name, fen, side, answer, looks, marks) in cases {
            let app = ChessApp(player: side, from: try XCTUnwrap(ChessPosition(fen: fen)), firstReplyAfter: looks, marksMoves: marks), model = FakeModel()
            model.reply(answer)
            let (loop, statuses, metrics) = loop(app, model)
            await loop.handle(utterance: "play this chess game for me")
            await finish(metrics)
            let report = try XCTUnwrap(metrics.values.first, name)
            print("MEASURED chess, \(name): \(report.outcome), my moves \(report.actions), touches \(app.touches), illegal tries \(app.illegal), AI calls \(report.modelCalls), \(statuses.values.last(where: { $0.isForUser })?.detail ?? "")")
            XCTAssertEqual(report.outcome, .done, name)
            XCTAssertEqual(app.position.ending, .checkmate(winner: side), name)
            XCTAssertEqual(model.requests.count, 1, "\(name): the AI is only asked to begin")
        }
    }

    /// A move taken back, a new game, or a position that was set up by hand.
    func testGoesOnWhenTheBoardSuddenlyShowsSomethingElse() async throws {
        let other = try XCTUnwrap(ChessPosition(fen: "r2qkb1r/ppp2ppp/2n1bn2/3pp3/8/2NPPN2/PPP1BPPP/R1BQK2R w KQkq - 0 7"))
        let app = ChessApp(player: .white, surprise: (3, other)), model = FakeModel()
        model.reply(.play(.chess(asWhite: nil, position: "")))
        let (loop, _, metrics) = loop(app, model)
        await loop.handle(utterance: "play chess")
        await finish(metrics)
        XCTAssertEqual(app.position.ending, .checkmate(winner: .white))
        XCTAssertEqual(model.requests.count, 1)
    }

    /// A board that takes no touches is told as what it is, not as an error of the phone.
    func testSaysPlainlyWhenTheBoardTakesNoMoves() async throws {
        let app = ChessApp(player: .white), model = FakeModel()
        app.isFrozen = true
        for _ in 0..<8 { model.reply(.play(.chess(asWhite: nil, position: ""))) }
        let (loop, statuses, metrics) = loop(app, model)
        await loop.handle(utterance: "play chess")
        await finish(metrics)
        XCTAssertTrue(model.requests.values[1].history.last?.outcome.contains("doesn't take the move") == true, model.requests.values[1].history.last?.outcome ?? "")
        let failure = try XCTUnwrap(statuses.values.last { $0.phase == .error })
        XCTAssertEqual(failure.label, "Stuck")
        XCTAssertTrue(failure.detail.hasPrefix("Chess: "), failure.detail)
    }

    func testDoesNotCelebrateAGameThatWasOverBefore() async throws {
        let app = ChessApp(player: .white, from: try XCTUnwrap(ChessPosition(fen: "R5k1/5ppp/8/8/8/8/5PPP/6K1 b - - 0 1")), firstReplyAfter: 100_000), model = FakeModel()
        model.reply(.play(.chess(asWhite: nil, position: "")))
        model.reply(.done(summary: "x"))
        let (loop, _, metrics) = loop(app, model)
        await loop.handle(utterance: "play chess")
        await finish(metrics)
        XCTAssertTrue(model.requests.values.last?.history.last?.outcome.contains("over already") == true)
    }

    func testHandsBackWhenThereIsNoBoardAndWhenSomethingCoversIt() async throws {
        let model = FakeModel()
        model.reply(.play(.chess(asWhite: true, position: "")))
        model.reply(.done(summary: "No board here"))
        let app = ChessApp(player: .white)
        app.covered = true
        let (loop, _, metrics) = loop(app, model)
        await loop.handle(utterance: "play chess")
        await finish(metrics)
        XCTAssertTrue(model.requests.values.last?.history.last?.outcome.contains("no chess board") == true)
    }

    func testStopEndsAGameAtOnceAndItCanBeTakenUpAgain() async throws {
        let app = ChessApp(player: .white), model = FakeModel()
        model.reply(.play(.chess(asWhite: true, position: "")))
        model.reply(.play(.chess(asWhite: true, position: "")))
        let (loop, _, metrics) = loop(app, model)
        await loop.handle(utterance: "play chess")
        let end = Date().addingTimeInterval(60)
        while app.touches < 8, Date() < end { try? await Task.sleep(nanoseconds: 1_000_000) }
        await loop.handle(utterance: "stop")
        while metrics.count == 0, Date() < end { try? await Task.sleep(nanoseconds: 1_000_000) }
        let touches = app.touches
        try? await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertEqual(app.touches, touches, "nothing is touched after a stop")
        XCTAssertEqual(metrics.values.first?.outcome, .interrupted)
        await loop.handle(utterance: "continue")
        let late = Date().addingTimeInterval(240)
        while metrics.count < 2, Date() < late { try? await Task.sleep(nanoseconds: 5_000_000) }
        XCTAssertEqual(app.position.ending, .checkmate(winner: .white), "it knows the game from before, without a FEN")
    }

    func testPlaysTicTacToeAndConnectFour() async throws {
        for (columns, rows, title) in [(3, 3, "Tic-tac-toe"), (7, 6, "Connect Four")] {
            let app = CellApp(columns: columns, rows: rows), model = FakeModel()
            model.reply(.play(columns == 3 ? .ticTacToe(app.area, cells: app.text) : .connectFour(app.area, cells: app.text)))
            let (loop, _, metrics) = loop(app, model)
            await loop.handle(utterance: "play this")
            await finish(metrics)
            let report = try XCTUnwrap(metrics.values.first)
            print("MEASURED \(title) by looking and tapping: \(report.outcome), winner \(String(describing: app.winner)), my moves \(report.actions)")
            XCTAssertEqual(report.outcome, .done)
            XCTAssertNotEqual(app.winner, .them)
            XCTAssertTrue(app.winner == .me || !app.cells.contains(nil))
        }
    }

    func testNoticesAWrongReadingOfTheCells() async throws {
        let app = CellApp(columns: 3, rows: 3, cells: [.me, nil, nil, nil, .them, nil, nil, nil, nil]), model = FakeModel()
        model.reply(.play(.ticTacToe(app.area, cells: "M.......T")))
        model.reply(.play(.ticTacToe(app.area, cells: "M...T....")))
        let (loop, _, metrics) = loop(app, model)
        await loop.handle(utterance: "play on")
        await finish(metrics)
        XCTAssertEqual(model.requests.count, 2)
        XCTAssertTrue(model.requests.values.last?.history.last?.outcome.contains("don't match") == true)
        XCTAssertNotEqual(app.winner, .them)
    }
}
