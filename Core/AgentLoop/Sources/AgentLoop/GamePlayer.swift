// Added for YQcontrol (2026).

import Foundation
import GameBrains
import StardiveProtocol

/// Plays a board game to its end without asking the AI: it reads the board from pictures of the
/// screen, has an engine choose the moves, taps them, and looks whether each one happened.
///
/// It never guesses. When the board can't be found, doesn't fit what it was told, or changes in a way
/// the rules don't allow, it hands the game back with the reason, and the AI looks for itself.
struct GamePlayer: Sendable {
    enum Result: Sendable, Equatable {
        /// The game is over; the text says how, fit to read out.
        case finished(String)
        /// Something needs a look by the AI. The text says what, for the AI.
        case handedBack(String)
    }

    let phone: any PhoneControl
    let clock: any AgentClock
    /// Turns the JPEG of a look into pixels.
    let picture: @Sendable (Data) -> BoardImage?
    /// How long the engine may think about one move, in seconds.
    var thinking = 1.0
    /// How long the other side may take for a move, in seconds.
    var patience = 180.0
    /// The pause between two looks, on top of the time a look takes.
    var pause = 0.25
    /// Called with a line about what is going on, and once for every move made.
    let report: @Sendable (String) async -> Void
    let moved: @Sendable () async -> Void

    /// A picture with the size of the screen it shows.
    struct Look: Sendable {
        var image: BoardImage
        var screen: Observation
        /// Points per pixel.
        var scale: Double { screen.width / Double(image.width) }
    }

    private func look() async throws -> Look {
        for attempt in 0..<5 {
            try Task.checkCancellation()
            let seen = try await phone.glimpse()
            if let jpeg = seen.jpeg, let image = picture(jpeg) { return Look(image: image, screen: seen) }
            if attempt < 4 { try await clock.sleep(seconds: 0.3) }
        }
        throw TaskFailure.phone("The picture of the screen couldn't be read.")
    }

    private func tap(_ points: [(x: Double, y: Double)], on look: Look) async throws {
        let taps = points.map { Action.tapPoint(x: $0.x * look.scale, y: $0.y * look.scale) }
        if taps.count == 1 {
            try await phone.perform(taps[0], decidedFrom: look.screen)
        } else {
            try await phone.perform(taps: taps, decidedFrom: look.screen)
        }
    }

    // MARK: - Chess

    /// A chess game in progress, kept so that it can be taken up again after an interruption.
    struct ChessGame: Sendable, Equatable {
        /// The first position known, and the moves since.
        var start: ChessPosition
        var moves: [String] = []
        var now: ChessPosition
        var me: Side
        /// Whether black is at the bottom.
        var flipped: Bool

        /// The sides as the picture shows them, from its top left.
        static func asSeen(_ position: ChessPosition, flipped: Bool) -> [Side?] {
            (0..<64).map { cell in position.sides[square(at: cell, flipped: flipped)] }
        }

        static func square(at cell: Int, flipped: Bool) -> Int {
            let row = cell / 8, column = cell % 8
            return flipped ? row * 8 + (7 - column) : (7 - row) * 8 + column
        }

        func cell(of square: Int) -> Int {
            let file = square % 8, rank = square / 8
            return flipped ? rank * 8 + (7 - file) : (7 - rank) * 8 + file
        }

        mutating func play(_ move: String, _ next: ChessPosition) {
            moves.append(move)
            now = next
        }

        /// The one legal move that turns the position into what is seen; a pawn that arrives becomes a
        /// queen when nothing else is known.
        func move(leadingTo seen: [Side?]) -> (String, ChessPosition)? {
            let before = Self.asSeen(now, flipped: flipped)
            let differences = zip(before, seen).filter { $0 != $1 }.count
            guard (2...4).contains(differences) else { return nil }
            for move in now.legalMoves where move.count == 4 || move.hasSuffix("q") {
                guard let next = now.after(move), Self.asSeen(next, flipped: flipped) == seen else { continue }
                return (move, next)
            }
            return nil
        }
    }

    /// Works out the game on the screen, from the start position, a game played before or a FEN.
    static func recognise(_ seen: [Side?], asWhite: Bool?, position: String, before: ChessGame?) -> ChessGame? {
        if var game = before, asWhite == nil || asWhite == (game.me == .white) {
            if ChessGame.asSeen(game.now, flipped: game.flipped) == seen { return game }
            if let (move, next) = game.move(leadingTo: seen) {
                game.play(move, next)
                return game
            }
        }
        let starts = [position.isEmpty ? nil : ChessPosition(fen: position), ChessPosition.start].compactMap { $0 }
        for start in starts {
            for flipped in asWhite == false ? [true, false] : [false, true] {
                let me: Side = asWhite.map { $0 ? .white : .black } ?? (flipped ? .black : .white)
                var game = ChessGame(start: start, now: start, me: me, flipped: flipped)
                if ChessGame.asSeen(start, flipped: flipped) == seen { return game }
                if let (move, next) = game.move(leadingTo: seen) {
                    game.play(move, next)
                    return game
                }
            }
        }
        return nil
    }

    /// `keep` is told the game after every move.
    func playChess(asWhite: Bool?, position: String, before: ChessGame?, keep: @Sendable (ChessGame) async -> Void) async throws -> Result {
        var current = try await look()
        guard var frame = ChessVision.findBoard(in: current.image) else {
            return .handedBack("no chess board can be seen; go to the board first, and close anything that covers it")
        }
        var seen = ChessVision.read(current.image, frame)
        guard var game = Self.recognise(seen, asWhite: asWhite, position: position, before: before) else {
            return .handedBack(position.isEmpty
                ? "the game isn't at its start; play chess again with the FEN of the board you see"
                : "that FEN doesn't match the board; compare it with the screenshot square by square (\(Self.describe(seen)))")
        }
        await keep(game)

        /// Looks until `wanted` accepts what is on the board, or `seconds` have passed.
        func wait(_ seconds: Double, until wanted: ([Side?]) -> Bool) async throws -> Bool {
            let end = clock.now().addingTimeInterval(seconds)
            var lostSince: Date?
            while true {
                try await clock.sleep(seconds: pause)
                current = try await look()
                if ChessVision.isThere(frame, in: current.image) {
                    lostSince = nil
                    seen = ChessVision.read(current.image, frame)
                    if wanted(seen) { return true }
                } else if let found = ChessVision.findBoard(in: current.image) {
                    frame = found
                } else {
                    // Something covers the board, such as the result of the game.
                    let since = lostSince ?? clock.now()
                    lostSince = since
                    if clock.now().timeIntervalSince(since) > 6 { throw Lost() }
                }
                if clock.now() >= end { return false }
            }
        }

        do {
            while true {
                try Task.checkCancellation()
                if let ending = game.now.ending { return .finished(Self.text(ending, for: game.me)) }
                if game.now.toMove == game.me {
                    await report("Chess · thinking")
                    guard let move = await Stockfish.bestMove(from: game.start, moves: game.moves, seconds: thinking),
                          let next = game.now.after(move),
                          let from = ChessPosition.square(named: move.prefix(2)), let to = ChessPosition.square(named: move.dropFirst(2).prefix(2)) else {
                        return .handedBack("the chess engine found no move")
                    }
                    try Task.checkCancellation()
                    await report("Chess · playing \(move.prefix(2)) to \(move.dropFirst(2).prefix(2))")
                    let after = ChessGame.asSeen(next, flipped: game.flipped)
                    var reply: (String, ChessPosition)?
                    var probe = game
                    probe.play(move, next)
                    func happened(_ seen: [Side?]) -> Bool {
                        if seen == after { return true }
                        // The other side may have answered already.
                        reply = probe.move(leadingTo: seen)
                        return reply != nil
                    }
                    var isDone = false
                    let a = frame.centre(of: game.cell(of: from)), b = frame.centre(of: game.cell(of: to))
                    for attempt in 0..<3 where !isDone {
                        if attempt == 1 {
                            // Some boards want the piece dragged.
                            try await phone.perform(.drag(fromX: a.x * current.scale, fromY: a.y * current.scale,
                                                          toX: b.x * current.scale, toY: b.y * current.scale), decidedFrom: current.screen)
                        } else {
                            try await tap([a, b], on: current)
                        }
                        if move.count == 5 {
                            // The choice of pieces opens on the square itself, with the queen on it.
                            try await clock.sleep(seconds: 0.6)
                            current = try await look()
                            if !ChessVision.isThere(frame, in: current.image) || !happened(ChessVision.read(current.image, frame)) { try await tap([b], on: current) }
                        }
                        isDone = try await wait(2.5, until: happened)
                    }
                    guard isDone else {
                        return .handedBack("the move \(move) didn't happen on the board; look at the screen, it may not be your turn or the game may be over")
                    }
                    game.play(move, next)
                    await moved()
                    if let (answer, position) = reply { game.play(answer, position) }
                    await keep(game)
                } else {
                    await report("Chess · waiting for the other side")
                    var answer: (String, ChessPosition)?
                    let probe = game
                    let came = try await wait(patience) { seen in
                        answer = probe.move(leadingTo: seen)
                        return answer != nil
                    }
                    guard came, let (move, position) = answer else {
                        return .handedBack(ChessGame.asSeen(game.now, flipped: game.flipped) == seen
                            ? "the other side hasn't moved for \(Int(patience / 60)) minutes"
                            : "the board changed in a way that can't be followed; play chess again with the FEN of the board you see")
                    }
                    game.play(move, position)
                    await keep(game)
                }
            }
        } catch is Lost {
            return .handedBack("something covers the board; the game may be over")
        }
    }

    private struct Lost: Error {}

    private static func text(_ ending: ChessPosition.Ending, for me: Side) -> String {
        switch ending {
        case .checkmate(let winner): winner == me ? "Checkmate. I won." : "Checkmate. I lost."
        case .stalemate: "Stalemate. It's a draw."
        case .tooFewPieces: "It's a draw. Nobody has enough pieces left."
        }
    }

    /// The board as eight short rows, to help the AI find its mistake.
    static func describe(_ seen: [Side?]) -> String {
        "white and black pieces seen from the top: " + (0..<8).map { row in
            seen[(row * 8)..<(row * 8 + 8)].map { $0 == nil ? "." : $0 == .white ? "w" : "b" }.joined()
        }.joined(separator: "/")
    }

    // MARK: - Tic-tac-toe and Connect Four

    /// Reads "M...T....": M mine, T theirs. Slashes and spaces don't count.
    static func owners(_ text: String, count: Int) -> [Owner?]? {
        var cells: [Owner?] = []
        for character in text.uppercased() where !"/ |,\n".contains(character) {
            switch character {
            case "M": cells.append(.me)
            case "T": cells.append(.them)
            case ".", "-", "_", "0": cells.append(nil)
            default: return nil
            }
        }
        return cells.count == count ? cells : nil
    }

    func playTicTacToe(in area: ScreenArea, cells text: String) async throws -> Result {
        guard let cells = Self.owners(text, count: 9) else { return .handedBack("write nine cells: M mine, T theirs, a dot for an empty one") }
        return try await playCells("Tic-tac-toe", in: area, columns: 3, rows: 3, cells: cells, rules: CellRules(
            choose: { TicTacToe(cells: $0).bestMove() },
            winner: { TicTacToe(cells: $0).winner },
            isAllowed: { cells, cell in cells[cell] == nil },
            fits: { image, frame, cells in
                let ink = GridVision.ink(in: image, frame)
                let drawn = cells.indices.filter { cells[$0] != nil }.map { ink[$0] }, empty = cells.indices.filter { cells[$0] == nil }.map { ink[$0] }
                guard let least = drawn.min(), let most = empty.max() else { return true }
                return least > most
            }
        ))
    }

    func playConnectFour(in area: ScreenArea, cells text: String) async throws -> Result {
        guard let cells = Self.owners(text, count: 42), ConnectFour(cells: cells).isPossible else {
            return .handedBack("write the six rows from the top, seven cells each: M mine, T theirs, a dot for an empty one; discs always rest on others")
        }
        let time = thinking * 0.8
        return try await playCells("Connect Four", in: area, columns: 7, rows: 6, cells: cells, rules: CellRules(
            choose: { cells in
                let game = ConnectFour(cells: cells)
                return game.bestColumn(seconds: time).flatMap { game.landing(in: $0) }
            },
            winner: { ConnectFour(cells: $0).winner },
            isAllowed: { cells, cell in ConnectFour(cells: cells).landing(in: cell % 7) == cell },
            fits: { image, frame, cells in
                let colours = GridVision.colours(in: image, frame)
                func middle(_ owner: Owner?) -> (r: Int, g: Int, b: Int)? {
                    let mine = cells.indices.filter { cells[$0] == owner }.map { colours[$0] }
                    guard !mine.isEmpty else { return nil }
                    return (mine.map(\.r).reduce(0, +) / mine.count, mine.map(\.g).reduce(0, +) / mine.count, mine.map(\.b).reduce(0, +) / mine.count)
                }
                let groups: [(owner: Owner?, colour: (r: Int, g: Int, b: Int))] = [Owner?.none, .me, .them].compactMap { owner in middle(owner).map { (owner, $0) } }
                func apart(_ a: (r: Int, g: Int, b: Int), _ b: (r: Int, g: Int, b: Int)) -> Int { abs(a.r - b.r) + abs(a.g - b.g) + abs(a.b - b.b) }
                return cells.indices.allSatisfy { cell in
                    groups.min { apart($0.colour, colours[cell]) < apart($1.colour, colours[cell]) }?.owner == cells[cell]
                }
            }
        ))
    }

    struct CellRules: Sendable {
        let choose: @Sendable ([Owner?]) -> Int?
        let winner: @Sendable ([Owner?]) -> Owner?
        let isAllowed: @Sendable ([Owner?], Int) -> Bool
        let fits: @Sendable (BoardImage, BoardFrame, [Owner?]) -> Bool
    }

    private func playCells(_ title: String, in area: ScreenArea, columns: Int, rows: Int, cells: [Owner?], rules: CellRules) async throws -> Result {
        var current = try await look()
        let scale = current.scale
        let frame = BoardFrame(x: area.left / scale, y: area.top / scale, cellWidth: (area.right - area.left) / scale / Double(columns),
                               cellHeight: (area.bottom - area.top) / scale / Double(rows), columns: columns, rows: rows)
        guard frame.cellWidth >= 12, frame.cellHeight >= 12, area.left >= 0, area.top >= 0, area.right <= current.screen.width,
              area.bottom <= current.screen.height else { return .handedBack("the board's corners are wrong; give its left, top, right and bottom edges") }
        guard rules.fits(current.image, frame, cells) else {
            return .handedBack("the cells you wrote don't match the picture; look at every cell again and check the board's edges")
        }
        var cells = cells
        var still = current.image

        /// Looks until cells that were empty have changed and the board has come to rest. Nil when time is up.
        func changes(_ seconds: Double, include wanted: Int?) async throws -> [Int]? {
            let end = clock.now().addingTimeInterval(seconds)
            var last = current.image
            while true {
                try await clock.sleep(seconds: pause)
                current = try await look()
                let moving = !GridVision.changes(from: last, to: current.image, frame).isEmpty
                last = current.image
                if !moving {
                    let new = GridVision.changes(from: still, to: current.image, frame).filter { cells[$0] == nil }
                    if !new.isEmpty, wanted == nil || new.contains(wanted!) { return new }
                }
                if clock.now() >= end { return nil }
            }
        }

        func over() -> Result? {
            if let winner = rules.winner(cells) { return .finished(winner == .me ? "\(title): I won." : "\(title): I lost.") }
            return cells.contains(nil) ? nil : .finished("\(title): it's a draw.")
        }

        while true {
            try Task.checkCancellation()
            if let result = over() { return result }
            let mine = cells.filter { $0 == .me }.count, theirs = cells.filter { $0 == .them }.count
            if mine <= theirs {
                await report("\(title) · my turn")
                let board = cells
                guard let cell = await Task.detached(operation: { rules.choose(board) }).value else { return .handedBack("no move was found") }
                try Task.checkCancellation()
                var new: [Int]?
                for _ in 0..<2 where new == nil {
                    try await tap([frame.centre(of: cell)], on: current)
                    new = try await changes(2.5, include: cell)
                }
                guard let new else {
                    return .handedBack("my move didn't show on the board; look at the screen, it may not be your turn or the game may be over")
                }
                cells[cell] = .me
                await moved()
                still = current.image
                let others = new.filter { $0 != cell }
                if others.isEmpty { continue }
                // They answered before the board came to rest.
                guard rules.winner(cells) == nil else { continue }
                guard others.count == 1, rules.isAllowed(cells, others[0]) else {
                    return .handedBack("the board changed in more than one place; read it again")
                }
                cells[others[0]] = .them
            } else {
                await report("\(title) · waiting for the other side")
                guard let new = try await changes(patience, include: nil) else { return .handedBack("the other side hasn't moved for \(Int(patience / 60)) minutes") }
                guard new.count == 1, rules.isAllowed(cells, new[0]) else { return .handedBack("the board changed in more than one place; read it again") }
                cells[new[0]] = .them
                still = current.image
            }
        }
    }
}
