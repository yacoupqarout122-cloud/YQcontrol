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

/// A chess app with a computer opponent that moves at random. Some touches get lost, as on a real phone.
private final class ChessApp: PhoneControl, @unchecked Sendable {
    private let lock = NSLock()
    private(set) var position: ChessPosition
    private let player: Side
    private var random = Seeded(seed: 11)
    private var selected: Int?
    private var waitingToBecome: (Int, Int)?
    private var looksUntilReply = 0
    private(set) var touches = 0, lost = 0, illegal = 0, promotions = 0
    var covered = false
    let top = 230, cell = 55

    init(player: Side, from position: ChessPosition = .start) {
        self.player = player
        self.position = position
        if position.toMove != player { looksUntilReply = 2 }
    }

    private func screen() -> Observation {
        var canvas = Canvas()
        for spot in 0..<64 {
            let row = spot / 8, column = spot % 8
            let square = player == .black ? row * 8 + 7 - column : (7 - row) * 8 + column
            let light: (UInt8, UInt8, UInt8) = square == selected ? (245, 246, 130) : (235, 236, 208), dark: (UInt8, UInt8, UInt8) = square == selected ? (185, 202, 67) : (119, 149, 86)
            canvas.box(column * cell, top + row * cell, cell, cell, (row + column) % 2 == 0 ? light : dark)
            guard let piece = position.board[square] else { continue }
            let x = (Double(column) + 0.5) * Double(cell), y = Double(top) + (Double(row) + 0.5) * Double(cell)
            canvas.disc(x, y, 21, piece.isUppercase ? (60, 60, 60) : (30, 30, 30))
            canvas.disc(x, y, 18, piece.isUppercase ? (249, 249, 249) : (84, 81, 80))
        }
        if covered { canvas.box(30, 250, 380, 400, (250, 250, 250)) }
        return Observation(jpeg: Data(canvas.rgb), width: 440, height: 956, elements: [], appBundleID: "chess")
    }

    func observe(includeImage: Bool) async throws -> Observation { try await glimpse() }

    func glimpse() async throws -> Observation {
        lock.withLock {
            if looksUntilReply > 0 {
                looksUntilReply -= 1
                if looksUntilReply == 0, let move = position.legalMoves.randomElement(using: &random), let next = position.after(move) { position = next }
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
        if next.ending == nil { looksUntilReply = Int.random(in: 1...4, using: &random) }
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

    func testAsksForTheBoardAgainWhenTheFenIsWrong() async throws {
        let fen = "r1bqkbnr/pppp1ppp/2n5/4p3/2B1P3/5Q2/PPPP1PPP/RNB1K1NR w KQkq - 0 1"
        let app = ChessApp(player: .white, from: try XCTUnwrap(ChessPosition(fen: fen))), model = FakeModel()
        model.reply(.play(.chess(asWhite: true, position: "")))
        model.reply(.play(.chess(asWhite: true, position: "r1bqkbnr/pppp1ppp/2n5/4p3/2B1P3/5Q2/PPPP1PPP/RNB1K2R w KQkq - 0 1")))
        model.reply(.play(.chess(asWhite: true, position: fen)))
        let (loop, _, metrics) = loop(app, model)
        await loop.handle(utterance: "go on with my chess game")
        await finish(metrics)
        XCTAssertEqual(app.position.ending, .checkmate(winner: .white))
        let outcomes = model.requests.values.last?.history.map(\.outcome) ?? []
        XCTAssertEqual(outcomes.count, 2)
        XCTAssertTrue(outcomes[0].contains("isn't at its start"), "\(outcomes)")
        XCTAssertTrue(outcomes[1].contains("doesn't match"), "\(outcomes)")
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
