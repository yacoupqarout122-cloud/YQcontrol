// Added for YQcontrol (2026).

import Foundation
import GameBrains
import StardiveProtocol

/// Plays a board game to its end without asking the AI: it reads the board from pictures of the
/// screen, has an engine choose the moves, taps them, and looks whether each one happened.
///
/// Chess can be taken over at any point: the pieces, the sides and whose turn it is are read from the
/// picture, and read anew whenever the board shows something else than expected. When the board can't be
/// found or takes no moves, the game is handed back with the reason, and the AI looks for itself.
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
            (0..<64).map { cell in position.sides[BoardReading.square(at: cell, flipped: flipped)] }
        }

        func cell(of square: Int) -> Int {
            let file = square % 8, rank = square / 8
            return flipped ? rank * 8 + (7 - file) : (7 - rank) * 8 + file
        }

        /// The side the board is turned to: nearly always the user's.
        var bottom: Side { flipped ? .black : .white }

        mutating func play(_ move: String, _ next: ChessPosition) {
            moves.append(move)
            now = next
        }

        /// The one legal move that turns the position into what is seen. A pawn that arrives becomes what
        /// is seen on its square, or a queen.
        func move(leadingTo seen: BoardReading) -> (String, ChessPosition)? {
            let sides = seen.sides, before = Self.asSeen(now, flipped: flipped)
            let differences = zip(before, sides).filter { $0 != $1 }.count
            guard (2...4).contains(differences) else { return nil }
            var arrived: (String, ChessPosition)?
            for move in now.legalMoves {
                guard let next = now.after(move), Self.asSeen(next, flipped: flipped) == sides else { continue }
                guard move.count == 5, let to = ChessPosition.square(named: move.dropFirst(2).prefix(2)) else { return (move, next) }
                if seen.pieces[cell(of: to)] == next.board[to] { return (move, next) }
                if arrived == nil || move.hasSuffix("q") { arrived = (move, next) }
            }
            return arrived
        }

        /// The same game when `me` can no longer castle.
        func withoutCastling() -> ChessGame? {
            var parts = now.fen.split(separator: " ").map(String.init)
            guard parts.count > 2, parts[2] != "-" else { return nil }
            parts[2] = String(parts[2].filter { $0.isUppercase != (me == .white) })
            guard let position = ChessPosition(fen: parts.joined(separator: " ")) else { return nil }
            return ChessGame(start: position, now: position, me: me, flipped: flipped)
        }
    }

    /// Works out the game on the screen: from a game played before, its start, what stands on the squares,
    /// or a FEN from the AI. `isSure` is false when the picture doesn't tell whose turn it is.
    /// `flipped` is set when it was found out that black sits at the bottom, or that it doesn't.
    static func recognise(_ seen: BoardReading, asWhite: Bool?, position: String, before: ChessGame?, flipped turned: Bool? = nil) -> (game: ChessGame, isSure: Bool)? {
        let sides = seen.sides
        if var game = before, asWhite == nil || asWhite == (game.me == .white) {
            let standing = zip(0..<64, seen.pieces).filter { $0.1 != nil && game.now.board[BoardReading.square(at: $0.0, flipped: game.flipped)] == $0.1 }.count
            if ChessGame.asSeen(game.now, flipped: game.flipped) == sides, standing * 10 >= sides.compactMap({ $0 }).count * 8 { return (game, true) }
            if let (move, next) = game.move(leadingTo: seen) {
                game.play(move, next)
                return (game, true)
            }
        }
        func side(_ flipped: Bool) -> Side { asWhite.map { $0 ? .white : .black } ?? (flipped ? .black : .white) }
        // The start of a game is known by the sides alone, whatever the pieces look like.
        for flipped in [false, true] {
            var game = ChessGame(start: .start, now: .start, me: side(flipped), flipped: flipped)
            if ChessGame.asSeen(.start, flipped: flipped) == sides { return (game, true) }
            if let (move, next) = game.move(leadingTo: seen) {
                game.play(move, next)
                return (game, true)
            }
        }
        let flipped = turned ?? seen.isFlipped ?? before?.flipped ?? (asWhite == false)
        // The AI is only asked for a FEN when the reading led nowhere, so one that fits comes first.
        if !position.isEmpty, let told = ChessPosition(fen: position) {
            for flipped in [flipped, !flipped] where ChessGame.asSeen(told, flipped: flipped) == sides {
                return (ChessGame(start: told, now: told, me: side(flipped), flipped: flipped), false)
            }
        }
        if let (known, isSure) = seen.position(flipped: flipped, me: side(flipped)) {
            return (ChessGame(start: known, now: known, me: side(flipped), flipped: flipped), isSure)
        }
        return nil
    }

    /// `keep` is told the game after every move.
    func playChess(asWhite: Bool?, position: String, before: ChessGame?, keep: @Sendable (ChessGame) async -> Void) async throws -> Result {
        var current = try await look()
        var place = ChessVision.findBoard(in: current.image)
        for _ in 0..<3 where place == nil {
            // The board may still be sliding in.
            try await clock.sleep(seconds: 0.7)
            current = try await look()
            place = ChessVision.findBoard(in: current.image)
        }
        guard var frame = place else {
            return .handedBack("no chess board can be seen; go to the board first, and close anything that covers it")
        }
        var seen = ChessVision.read(current.image, frame)
        var asWhite = asWhite, turned: Bool?

        /// Looks until `wanted` accepts what is on the board, or something else has settled there, or
        /// `seconds` have passed.
        enum Waited { case came, changed, nothing }
        func wait(_ seconds: Double, whileShowing old: [Side?], until wanted: (BoardReading) -> Bool) async throws -> Waited {
            let end = clock.now().addingTimeInterval(seconds)
            var lostSince: Date?
            var strange: (sides: [Side?], looks: Int)?
            while true {
                try await clock.sleep(seconds: pause)
                current = try await look()
                if ChessVision.isThere(frame, in: current.image) {
                    lostSince = nil
                    seen = ChessVision.read(current.image, frame)
                    if wanted(seen) { return .came }
                    if seen.sides == old {
                        strange = nil
                    } else {
                        strange = strange?.sides == seen.sides ? (seen.sides, strange!.looks + 1) : (seen.sides, 1)
                        // Pieces on their way somewhere don't stand still for this long.
                        if strange!.looks >= 5 { return .changed }
                    }
                } else if let found = ChessVision.findBoard(in: current.image) {
                    frame = found
                } else {
                    // Something covers the board, such as the result of the game.
                    let since = lostSince ?? clock.now()
                    lostSince = since
                    if clock.now().timeIntervalSince(since) > 6 { throw Lost() }
                }
                if clock.now() >= end { return .nothing }
            }
        }

        /// Reads the whole board anew, until the pieces stand still in a way chess allows.
        func readAnew(after old: ChessGame?) async throws -> (game: ChessGame, isSure: Bool)? {
            var last: BoardReading?
            for _ in 0..<6 {
                if ChessVision.isThere(frame, in: current.image) || ChessVision.findBoard(in: current.image).map({ frame = $0 }) != nil {
                    seen = ChessVision.read(current.image, frame)
                    if last?.pieces == seen.pieces, let found = Self.recognise(seen, asWhite: asWhite, position: position, before: old, flipped: turned) { return found }
                    last = seen
                }
                try await clock.sleep(seconds: 0.4)
                current = try await look()
            }
            return nil
        }

        do {
            guard var (game, isSure) = try await readAnew(after: before) else {
                return .handedBack("the pieces can't be read for certain. I see \(seen.placement(flipped: seen.isFlipped ?? false)) as the board of a FEN. "
                    + "Compare it with the screenshot, then play chess again with the corrected FEN")
            }
            if let ending = game.now.ending, game.moves.isEmpty {
                return .handedBack("the game on this board is over already (\(Self.text(ending, for: game.me))) Start a new one first")
            }
            await keep(game)
            var failures = 0, surprises = 0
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
                    let old = ChessGame.asSeen(game.now, flipped: game.flipped), after = ChessGame.asSeen(next, flipped: game.flipped)
                    var reply: (String, ChessPosition)?
                    var probe = game
                    probe.play(move, next)
                    func happened(_ seen: BoardReading) -> Bool {
                        if seen.sides == after { return true }
                        // The other side may have answered already.
                        reply = probe.move(leadingTo: seen)
                        return reply != nil
                    }
                    var result = Waited.nothing
                    let a = game.cell(of: from), b = game.cell(of: to)
                    for attempt in 0..<(isSure ? 3 : 2) where result == .nothing {
                        let start = frame.centre(of: a), end = frame.centre(of: b)
                        if attempt == 1 {
                            // Some boards want the piece dragged.
                            try await phone.perform(.drag(fromX: start.x * current.scale, fromY: start.y * current.scale,
                                                          toX: end.x * current.scale, toY: end.y * current.scale), decidedFrom: current.screen)
                        } else {
                            // The piece, then its new square, with a moment between them for the app to notice.
                            try await tap([start], on: current)
                            try await clock.sleep(seconds: attempt == 0 ? 0.2 : 0.7)
                            try await tap([end], on: current)
                        }
                        if move.count == 5 {
                            // The choice of pieces opens on the square itself, with the queen on it.
                            try await clock.sleep(seconds: 0.6)
                            current = try await look()
                            if !ChessVision.isThere(frame, in: current.image) || !happened(ChessVision.read(current.image, frame)) { try await tap([end], on: current) }
                        }
                        result = try await wait(attempt == 0 ? 2.5 : 3.5, whileShowing: old, until: happened)
                    }
                    if result == .came {
                        (failures, surprises, isSure) = (0, 0, true)
                        game.play(move, next)
                        await moved()
                        if let (answer, position) = reply { game.play(answer, position) }
                        await keep(game)
                        continue
                    }
                    if result == .nothing {
                        if turned == nil, seen.isFlipped == nil {
                            // Few pieces are left, and perhaps I took the wrong side for the bottom one.
                            turned = !game.flipped
                            asWhite = game.flipped
                        } else {
                            failures += 1
                        }
                        if failures >= 2 {
                            return .handedBack("the board shows \(game.now.fen) and doesn't take the move \(move); look at the screen: the game may be over, "
                                + "need a button pressed first, it may be the other side's turn, or a piece is read wrongly: then play chess again with the corrected FEN")
                        }
                        // Perhaps the king has moved before, and I can't know.
                        if "kK".contains(game.now.board[from] ?? " "), abs(from - to) == 2, let other = game.withoutCastling() {
                            game = other
                            continue
                        }
                        if game.me != game.bottom {
                            // I was told the wrong side: the user's is the one at the bottom.
                            asWhite = game.bottom == .white
                        } else if !isSure {
                            // Perhaps it is the other side's turn.
                            await report("Chess · waiting for the other side")
                            _ = try await wait(20, whileShowing: old) { _ in false }
                        }
                    }
                } else {
                    await report("Chess · waiting for the other side")
                    var answer: (String, ChessPosition)?
                    let probe = game, isTold = game.me != game.bottom
                    let result = try await wait(isTold && !isSure ? 15 : patience, whileShowing: ChessGame.asSeen(game.now, flipped: game.flipped)) { seen in
                        answer = probe.move(leadingTo: seen)
                        return answer != nil
                    }
                    if result == .came, let (move, position) = answer {
                        (failures, surprises, isSure) = (0, 0, true)
                        game.play(move, position)
                        await keep(game)
                        continue
                    }
                    if result == .nothing {
                        guard isTold else { return .handedBack("the other side hasn't moved for \(Int(patience / 60)) minutes") }
                        asWhite = game.bottom == .white
                    }
                }
                // Something else is on the board than what the moves led to, such as a new game or a move
                // taken back. The picture is right.
                let old = game
                surprises += 1
                guard surprises <= 8, let anew = try await readAnew(after: nil) else {
                    return .handedBack("the board can't be followed any more. I see \(seen.placement(flipped: game.flipped)) as the board of a FEN")
                }
                (game, isSure) = anew
                if turned == nil, seen.isFlipped == nil { turned = old.flipped }
                if game.now.board == old.now.board, game.me == old.me, game.now.toMove == old.now.toMove { game = old }
                await keep(game)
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
