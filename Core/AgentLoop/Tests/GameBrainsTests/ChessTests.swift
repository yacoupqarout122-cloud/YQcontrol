// Added for YQcontrol (2026).

import XCTest
@testable import GameBrains

final class ChessTests: XCTestCase {
    /// The known numbers of positions after a few moves prove the rules: castling, en passant,
    /// promotion, pins and checks.
    func testTheRulesAreComplete() throws {
        func count(_ position: ChessPosition, _ depth: Int) -> Int {
            let moves = position.legalMoves
            return depth == 1 ? moves.count : moves.reduce(0) { $0 + count(position.after($1)!, depth - 1) }
        }
        XCTAssertEqual(count(.start, 3), 8902)
        XCTAssertEqual(count(try XCTUnwrap(ChessPosition(fen: "r3k2r/p1ppqpb1/bn2pnp1/3PN3/1p2P3/2N2Q1p/PPPBBPPP/R3K2R w KQkq - 0 1")), 2), 2039)
        XCTAssertEqual(count(try XCTUnwrap(ChessPosition(fen: "8/2p5/3p4/KP5r/1R3p1k/8/4P1P1/8 w - - 0 1")), 3), 2812)
    }

    func testReadsAFenTheWayAnAIWritesIt() throws {
        XCTAssertEqual(ChessPosition(fen: "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR"), .start)
        // Castling rights that can't be are dropped; the engine would search for the missing rook forever.
        let moved = try XCTUnwrap(ChessPosition(fen: "4k3/8/8/8/8/8/8/4K3 w KQkq e9 x y"))
        XCTAssertEqual(moved.fen, "4k3/8/8/8/8/8/8/4K3 w - - 0 1")
        for wrong in ["", "hello", "8/8/8/8/8/8/8/8 w - - 0 1", "k7/8/8/8/8/8/8 w", "kk6/8/8/8/8/8/8/K7 w", "P3k3/8/8/8/8/8/8/4K3 w", "4k3/8/8/8/8/8/4R3/4K3 w - - 0 1",
                      "kK6/8/8/8/8/8/8/8 w"] {
            XCTAssertNil(ChessPosition(fen: wrong), wrong)
        }
    }

    func testKnowsWhenTheGameIsOver() throws {
        XCTAssertEqual(try XCTUnwrap(ChessPosition(fen: "R5k1/5ppp/8/8/8/8/5PPP/6K1 b - - 0 1")).ending, .checkmate(winner: .white))
        XCTAssertEqual(try XCTUnwrap(ChessPosition(fen: "7k/5Q2/6K1/8/8/8/8/8 b - - 0 1")).ending, .stalemate)
        XCTAssertEqual(try XCTUnwrap(ChessPosition(fen: "7k/8/6K1/8/8/8/8/6B1 b - - 0 1")).ending, .tooFewPieces)
        XCTAssertNil(ChessPosition.start.ending)
    }

    func testStockfishSolvesPuzzles() async throws {
        let puzzles = [
            ("6k1/5ppp/8/8/8/8/5PPP/R5K1 w - - 0 1", "a1a8"), // mate in 1
            ("kbK5/pp6/1P6/8/8/8/8/R7 w - - 0 1", "a1a6"), // mate in 2
            ("r1bqkbnr/pppp1ppp/2n5/4p2Q/2B1P3/8/PPPP1PPP/RNB1K1NR w KQkq - 0 1", "h5f7"),
            ("8/P7/8/8/8/8/k6K/8 w - - 0 1", "a7a8q"),
        ]
        for (fen, move) in puzzles {
            let found = await Stockfish.bestMove(from: try XCTUnwrap(ChessPosition(fen: fen)), seconds: 0.3)
            XCTAssertEqual(found, move, fen)
        }
    }

    // MARK: The board on a picture

    private struct Shot: Decodable { let file: String, fen: String, flipped: Bool, x: Double, y: Double, step: Double, theme: String, marked: Bool? }

    private func shots(_ name: String) throws -> [(Shot, BoardImage)] {
        guard let folder = ProcessInfo.processInfo.environment[name].map(URL.init(fileURLWithPath:)) else { throw XCTSkip("\(name) is not set") }
        let shots = try JSONDecoder().decode([Shot].self, from: Data(contentsOf: folder.appendingPathComponent("index.json")))
        XCTAssertGreaterThan(shots.count, 50)
        return try shots.map { ($0, try XCTUnwrap(Self.ppm(Data(contentsOf: folder.appendingPathComponent($0.file))))) }
    }

    /// Screenshots drawn by tools/chess_boards.py and tools/PieceTraining/boards.py: many colours, boards
    /// and pieces, both directions, marked squares, dots for possible moves, and JPEG noise.
    func testReadsEveryPieceFromScreenshots() throws {
        for (name, least) in [("CHESS_BOARDS", 0.98), ("CHESS_STYLES", 0.97)] {
            let shots = try shots(name)
            var found = 0, whole = 0, time = 0.0, error = 0.0, sideRight = 0, sideWrong = 0, turnRight = 0, turnWrong = 0, marked = 0, wrong: [String] = []
            for (shot, image) in shots {
                let began = Date()
                guard let frame = ChessVision.findBoard(in: image) else { XCTFail("no board in \(shot.file)"); continue }
                let seen = ChessVision.read(image, frame)
                time += Date().timeIntervalSince(began)
                if abs(frame.x - shot.x) <= 5, abs(frame.y - shot.y) <= 5, abs(frame.cellWidth - shot.step) <= 0.6 { found += 1 }
                error = max(error, abs(frame.x - shot.x), abs(frame.y - shot.y))
                let wanted = try XCTUnwrap(ChessPosition(fen: shot.fen))
                let right = (0..<64).filter { seen.pieces[$0] == wanted.board[BoardReading.square(at: $0, flipped: shot.flipped)] }.count
                guard right == 64 else {
                    wrong.append("\(shot.file) \(shot.theme) \(64 - right)")
                    continue
                }
                whole += 1
                XCTAssertEqual(seen.placement(flipped: shot.flipped), String(shot.fen.prefix { $0 != " " }))
                if let flipped = seen.isFlipped { if flipped == shot.flipped { sideRight += 1 } else { sideWrong += 1 } }
                if shot.marked == true {
                    marked += 1
                    if let last = seen.lastMove(flipped: shot.flipped) { if last.side == wanted.toMove.other { turnRight += 1 } else { turnWrong += 1 } }
                }
            }
            print("MEASURED \(name): found \(found) of \(shots.count) (at most \(String(format: "%.1f", error)) pixels off), every piece right on \(whole), "
                + "side at the bottom right on \(sideRight) and wrong on \(sideWrong), who moved last right on \(turnRight) and wrong on \(turnWrong) of \(marked), \(Int(time / Double(shots.count) * 1000)) ms each. Mistakes: \(wrong.prefix(8))")
            XCTAssertEqual(found, shots.count)
            XCTAssertGreaterThanOrEqual(Double(whole), Double(shots.count) * least)
            // Random games mix the pieces far more than real ones.
            XCTAssertGreaterThanOrEqual(Double(sideRight), Double(whole) * 0.75)
            XCTAssertLessThanOrEqual(Double(sideWrong), Double(whole) * 0.03)
            XCTAssertLessThanOrEqual(turnWrong, 6)
            XCTAssertGreaterThanOrEqual(Double(turnRight), Double(marked) * 0.8)
        }
    }

    func testKnowsWhoMovedLastAndWhatMayBeTakenInPassing() throws {
        // Black's pawn has just gone from d7 to d5, next to White's on e5.
        let after = try XCTUnwrap(ChessPosition(fen: "rnbqkbnr/ppp1pppp/8/3pP3/8/8/PPPP1PPP/RNBQKBNR w KQkq d6 0 3"))
        for flipped in [false, true] {
            func cell(_ name: String) -> Int { (0..<64).first { BoardReading.square(at: $0, flipped: flipped) == ChessPosition.square(named: name[...]) }! }
            let pieces = (0..<64).map { after.board[BoardReading.square(at: $0, flipped: flipped)] }
            let seen = BoardReading(pieces: pieces, marked: [cell("d7"), cell("d5")])
            XCTAssertEqual(seen.isFlipped, flipped)
            XCTAssertEqual(seen.lastMove(flipped: flipped)?.side, .black)
            let known = try XCTUnwrap(seen.position(flipped: flipped, me: .black))
            XCTAssertTrue(known.isSure)
            XCTAssertTrue(known.position.legalMoves.contains("e5d6"), known.position.fen)
            // Without marks it is taken to be the user's turn.
            let guess = try XCTUnwrap(BoardReading(pieces: pieces).position(flipped: flipped, me: .black))
            XCTAssertFalse(guess.isSure)
            XCTAssertEqual(guess.position.toMove, .black)
        }
        // Castled: the king's old and new square are marked.
        let castled = try XCTUnwrap(ChessPosition(fen: "r1bqkbnr/pppp1ppp/2n5/4p3/2B1P3/5N2/PPPP1PPP/RNBQ1RK1 b kq - 5 4"))
        let seen = BoardReading(pieces: (0..<64).map { castled.board[BoardReading.square(at: $0, flipped: false)] }, marked: [62, 60])
        XCTAssertEqual(seen.position(flipped: false, me: .white)?.position.toMove, .black)
        // A side in check has to move, whatever is marked.
        let check = try XCTUnwrap(ChessPosition(fen: "4k3/8/8/8/8/8/4R3/4K3 b - - 0 1"))
        let inCheck = try XCTUnwrap(BoardReading(pieces: (0..<64).map { check.board[BoardReading.square(at: $0, flipped: false)] }).position(flipped: false, me: .white))
        XCTAssertEqual(inCheck.position.toMove, .black)
        XCTAssertTrue(inCheck.isSure)
    }

    /// An AI says where a board is a little wrong; the lines of the picture put it right.
    func testMovesAGridOntoTheLinesOfThePicture() throws {
        for gap in [0, 1, 6, 10] {
            var rgb = [UInt8](repeating: 30, count: 440 * 956 * 3)
            let cell = 48, left = 28, top = 301
            for row in 0..<(cell * 9) {
                for column in 0..<(cell * 8) {
                    guard column % cell >= gap / 2, column % cell < cell - (gap - gap / 2), row % cell >= gap / 2, row % cell < cell - (gap - gap / 2) else { continue }
                    let i = ((top + row) * 440 + left + column) * 3, tone = [(200, 80, 60), (70, 160, 90), (240, 220, 120), (90, 90, 200)][(column / cell * 3 + row / cell * 5) % 4]
                    (rgb[i], rgb[i + 1], rgb[i + 2]) = (UInt8(tone.0), UInt8(tone.1), UInt8(tone.2))
                }
            }
            let image = try XCTUnwrap(BoardImage(width: 440, height: 956, rgb: rgb))
            for (offX, offY, wider) in [(0.0, 0.0, 0.0), (9, -12, 0), (-14, 8, 10), (6, 15, -16)] {
                let told = BoardFrame(x: Double(left) + offX, y: Double(top) + offY, cellWidth: Double(cell) + wider / 8, cellHeight: Double(cell) + wider / 9, columns: 8, rows: 9)
                let exact = GridVision.onLines(told, in: image)
                for corner in [0, 7, 64, 71] {
                    let middle = exact.centre(of: corner)
                    XCTAssertEqual(middle.x, Double(left) + (Double(corner % 8) + 0.5) * Double(cell), accuracy: 3, "gap \(gap), told \(offX) \(offY) \(wider)")
                    XCTAssertEqual(middle.y, Double(top) + (Double(corner / 8) + 0.5) * Double(cell), accuracy: 3, "gap \(gap), told \(offX) \(offY) \(wider)")
                }
            }
        }
        // Where there are no lines, it stays as it was told.
        let plain = try XCTUnwrap(BoardImage(width: 440, height: 956, rgb: [UInt8](repeating: 120, count: 440 * 956 * 3)))
        let told = BoardFrame(x: 20, y: 200, cellWidth: 50, cellHeight: 50, columns: 8, rows: 8)
        XCTAssertEqual(GridVision.onLines(told, in: plain), told)
    }

    /// An empty board has no pieces, not even the two kings that every game has.
    func testMakesUpNoPieces() throws {
        for (light, dark) in [((235, 237, 209), (120, 148, 87)), ((240, 217, 181), (181, 136, 99)), ((255, 255, 255), (136, 119, 183))] {
            var rgb = [UInt8](repeating: 40, count: 440 * 956 * 3)
            for y in 0..<440 {
                for x in 0..<440 {
                    let tone = (x / 55 + y / 55) % 2 == 0 ? light : dark, i = ((y + 230) * 440 + x) * 3
                    (rgb[i], rgb[i + 1], rgb[i + 2]) = (UInt8(tone.0), UInt8(tone.1), UInt8(tone.2))
                }
            }
            let image = try XCTUnwrap(BoardImage(width: 440, height: 956, rgb: rgb)), frame = try XCTUnwrap(ChessVision.findBoard(in: image))
            let seen = ChessVision.read(image, frame)
            XCTAssertEqual(seen.pieces.compactMap { $0 }, [])
            XCTAssertNil(seen.position(flipped: false, me: .white))
        }
    }

    func testSeesNoBoardWhereThereIsNone() {
        var random = Seeded(seed: 3)
        let noise = BoardImage(width: 440, height: 956, rgb: (0..<(440 * 956 * 3)).map { _ in UInt8.random(in: 0...255, using: &random) })!
        XCTAssertNil(ChessVision.findBoard(in: noise))
        XCTAssertNil(ChessVision.findBoard(in: BoardImage(width: 440, height: 956, rgb: [UInt8](repeating: 240, count: 440 * 956 * 3))!))
    }

    static func ppm(_ data: Data) -> BoardImage? {
        let bytes = [UInt8](data)
        var numbers: [Int] = [], index = 2
        while numbers.count < 3 {
            while bytes[index] <= 32 { index += 1 }
            var number = 0
            while bytes[index] > 32 { number = number * 10 + Int(bytes[index] - 48); index += 1 }
            numbers.append(number)
        }
        return BoardImage(width: numbers[0], height: numbers[1], rgb: Array(bytes[(index + 1)...]))
    }
}
