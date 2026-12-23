// Added for YQcontrol (2026).

import XCTest
@testable import GameBrains

final class SmallGamesTests: XCTestCase {
    /// Plays every game there is against every possible opponent.
    func testTicTacToeNeverLoses() {
        var results = [String: Int]()
        func play(_ game: TicTacToe, myTurn: Bool) {
            if let winner = game.winner { results[winner == .me ? "won" : "lost", default: 0] += 1; return }
            if game.isFull { results["drawn", default: 0] += 1; return }
            if myTurn {
                var next = game
                next.cells[game.bestMove()!] = .me
                play(next, myTurn: false)
            } else {
                for cell in game.cells.indices where game.cells[cell] == nil {
                    var next = game
                    next.cells[cell] = .them
                    play(next, myTurn: true)
                }
            }
        }
        play(TicTacToe(), myTurn: true)
        play(TicTacToe(), myTurn: false)
        print("MEASURED tic-tac-toe, every possible game: \(results.sorted { $0.key < $1.key })")
        XCTAssertNil(results["lost"])
        XCTAssertGreaterThan(results["won"] ?? 0, 100)
    }

    func testTicTacToeTakesTheWinBeforeItBlocks() {
        let m = Owner.me, t = Owner.them
        XCTAssertEqual(TicTacToe(cells: [m, m, nil, t, t, nil, nil, nil, nil]).bestMove(), 2)
        XCTAssertEqual(TicTacToe(cells: [m, nil, nil, t, t, nil, nil, nil, m]).bestMove(), 5)
        XCTAssertNil(TicTacToe(cells: [m, m, m, t, t, nil, nil, nil, nil]).bestMove())
    }

    private func four(_ rows: String...) -> ConnectFour {
        ConnectFour(cells: rows.joined().map { $0 == "M" ? .me : $0 == "T" ? .them : nil })
    }

    func testConnectFourWinsAndBlocks() {
        let empty = "......."
        let win = four(empty, empty, empty, "M......", "M..T...", "M..T.T.")
        XCTAssertTrue(win.isPossible)
        XCTAssertEqual(win.bestColumn(seconds: 0.2), 0)
        let block = four(empty, empty, empty, empty, ".M.....", ".MTTT..")
        XCTAssertEqual(block.bestColumn(seconds: 0.2), 5)
        XCTAssertEqual(four(empty, empty, "...M...", "..MT...", ".MTT...", "MTTM...").winner, .me)
        XCTAssertNil(four(empty, empty, empty, "..MT...", ".MTT...", "MTTM...").winner)
        XCTAssertFalse(four(empty, empty, empty, "M......", empty, empty).isPossible)
    }

    /// Against an opponent that sees its own wins and blocks mine, but looks no further.
    func testConnectFourBeatsACarefulBeginner() {
        var random = Seeded(seed: 5), results = [String: Int]()
        for round in 0..<12 {
            var game = ConnectFour(), mine = round % 2 == 0
            while game.winner == nil, !game.isFull {
                let column: Int
                if mine {
                    column = game.bestColumn(seconds: 0.05)!
                } else {
                    let open = (0..<7).filter { game.landing(in: $0) != nil }
                    func wins(_ owner: Owner) -> Int? {
                        open.first { column in
                            var next = game
                            next.cells[game.landing(in: column)!] = owner
                            return next.winner == owner
                        }
                    }
                    column = wins(.them) ?? wins(.me) ?? open.randomElement(using: &random)!
                }
                game.cells[game.landing(in: column)!] = mine ? .me : .them
                mine.toggle()
            }
            results[game.winner.map { $0 == .me ? "won" : "lost" } ?? "drawn", default: 0] += 1
        }
        print("MEASURED Connect Four against a careful beginner: \(results.sorted { $0.key < $1.key })")
        XCTAssertNil(results["lost"])
        XCTAssertGreaterThanOrEqual(results["won"] ?? 0, 10)
    }
}

struct Seeded: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed &* 0x9E37_79B9_7F4A_7C15 | 1 }
    mutating func next() -> UInt64 {
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        return state
    }
}
