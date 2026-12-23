// Added for YQcontrol (2026).

import Foundation

/// Makes a chess position out of what a picture shows: who sits at the bottom, who moved last and whose
/// turn it is. A picture taken in the middle of a game is enough.
extension BoardReading {
    /// The square, from a1 (0) to h8 (63), that a cell of the picture shows. `flipped`: black at the bottom.
    public static func square(at cell: Int, flipped: Bool) -> Int {
        let row = cell / 8, column = cell % 8
        return flipped ? row * 8 + (7 - column) : (7 - row) * 8 + column
    }

    /// Whether black sits at the bottom, nil when the picture doesn't tell. Each side starts at its own
    /// edge, and most of its pieces stay nearer to it; towards the end of a game, when few are left, only
    /// a clear difference counts. A pawn that has just moved tells it too: it never goes back.
    public var isFlipped: Bool? {
        func middle(_ side: Side) -> Double? {
            let rows = sides.indices.filter { sides[$0] == side }.map { Double($0 / 8) }
            return rows.isEmpty ? nil : rows.reduce(0, +) / Double(rows.count)
        }
        guard let white = middle(.white), let black = middle(.black) else { return nil }
        let count = pieces.compactMap { $0 }.count
        if abs(white - black) >= (count >= 18 ? 1 : count >= 10 ? 1.8 : 3) { return white < black }
        let fits = [false, true].filter { flipped in
            guard let last = lastMove(flipped: flipped) else { return false }
            return "pP".contains(onSquares(flipped)[last.to] ?? " ")
        }
        return fits.count == 1 ? fits[0] : nil
    }

    /// The first part of a FEN.
    public func placement(flipped: Bool) -> String {
        let board = onSquares(flipped)
        return (0..<8).map { row in
            var text = "", empty = 0
            for file in 0..<8 {
                if let piece = board[(7 - row) * 8 + file] {
                    if empty > 0 { text += String(empty) }
                    text.append(piece)
                    empty = 0
                } else {
                    empty += 1
                }
            }
            return empty > 0 ? text + String(empty) : text
        }.joined(separator: "/")
    }

    private func onSquares(_ flipped: Bool) -> [Character?] {
        var board = [Character?](repeating: nil, count: 64)
        for cell in 0..<64 { board[Self.square(at: cell, flipped: flipped)] = pieces[cell] }
        return board
    }

    /// The move that was played last, from the marked squares: an empty one and one with a piece that
    /// can have come from there.
    public func lastMove(flipped: Bool) -> (side: Side, from: Int, to: Int)? {
        let board = onSquares(flipped)
        let squares = marked.prefix(6).map { Self.square(at: $0, flipped: flipped) }
        for later in squares.indices.dropFirst() {
            for earlier in 0..<later {
                for (from, to) in [(squares[earlier], squares[later]), (squares[later], squares[earlier])] {
                    guard board[from] == nil, let piece = board[to] else { continue }
                    let side: Side = piece.isUppercase ? .white : .black
                    if Self.canHaveMoved(piece, side, from, to, board) { return (side, from, to) }
                }
            }
        }
        return nil
    }

    private static func canHaveMoved(_ piece: Character, _ side: Side, _ from: Int, _ to: Int, _ board: [Character?]) -> Bool {
        if "kK".contains(piece), abs(from - to) == 2, from / 8 == to / 8, from / 8 == (side == .white ? 0 : 7) { return true }
        let name = ChessPosition.name(of: from) + ChessPosition.name(of: to)
        // A pawn that arrived is something else now.
        let pawn: Character = side == .white ? "P" : "p"
        for before in Set([piece, from / 8 == (side == .white ? 6 : 1) && to / 8 == (side == .white ? 7 : 0) ? pawn : piece]) {
            var earlier = board
            earlier[from] = before
            // A pawn only goes sideways to take something.
            earlier[to] = before == pawn && from % 8 != to % 8 ? (side == .white ? "n" : "N") : nil
            var reading = BoardReading(pieces: Array(repeating: nil, count: 64))
            for cell in 0..<64 { reading.pieces[cell] = earlier[square(at: cell, flipped: false)] }
            let position = ChessPosition(fen: reading.placement(flipped: false) + (side == .white ? " w - - 0 1" : " b - - 0 1"))
            if position?.legalMoves.contains(where: { $0.hasPrefix(name) }) == true { return true }
        }
        return false
    }

    /// The whole position, or nil for a board that can't be. When the picture doesn't tell whose turn it
    /// is, it is that of `me`, and `isSure` is false.
    public func position(flipped: Bool, me: Side) -> (position: ChessPosition, isSure: Bool)? {
        let placement = placement(flipped: flipped)
        if ChessPosition.start.fen.hasPrefix(placement + " ") { return (.start, true) }
        let last = lastMove(flipped: flipped)
        var passant = "-"
        if let last, abs(last.from - last.to) == 16, "pP".contains(onSquares(flipped)[last.to] ?? " ") { passant = ChessPosition.name(of: (last.from + last.to) / 2) }
        func position(_ side: Side) -> ChessPosition? {
            ChessPosition(fen: "\(placement) \(side == .white ? "w" : "b") KQkq \(last?.side == side.other ? passant : "-") 0 1")
        }
        if let last, let known = position(last.side.other) { return (known, true) }
        // A side in check has to move.
        switch (position(me), position(me.other)) {
        case let (mine?, theirs): return (mine, last == nil && theirs == nil)
        case let (nil, theirs?): return (theirs, true)
        default: return nil
        }
    }
}
