// Added for YQcontrol (2026). The rules and the moves come from Stockfish 11 (GPLv3, see ../CStockfish).

import CStockfish
import Foundation

public enum Side: Sendable, Equatable {
    case white, black
    public var other: Side { self == .white ? .black : .white }
}

/// A chess position whose rules can be asked. Squares are numbered from a1 (0) to h8 (63), row by row.
public struct ChessPosition: Sendable, Equatable {
    public let fen: String
    public let board: [Character?]
    public let toMove: Side

    public static let start = ChessPosition(fen: "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1")!

    /// Reads a FEN as people and AIs write it: the parts after the board may be missing or wrong. Nil
    /// for a board that can't be a chess position.
    public init?(fen text: String) {
        let parts = text.split(whereSeparator: \.isWhitespace).map(String.init)
        guard let placement = parts.first else { return nil }
        let rows = placement.split(separator: "/", omittingEmptySubsequences: false)
        guard rows.count == 8 else { return nil }
        var board = [Character?](repeating: nil, count: 64)
        for (index, row) in rows.enumerated() {
            var file = 0
            for character in row {
                if let empty = character.wholeNumberValue, (1...8).contains(empty) {
                    file += empty
                } else {
                    guard "pnbrqkPNBRQK".contains(character), file < 8 else { return nil }
                    board[(7 - index) * 8 + file] = character
                    file += 1
                }
            }
            guard file == 8 else { return nil }
        }
        let pieces = board.compactMap { $0 }
        for side in [pieces.filter(\.isUppercase), pieces.filter(\.isLowercase)] {
            guard side.count <= 16, side.filter({ "kK".contains($0) }).count == 1, side.filter({ "pP".contains($0) }).count <= 8 else { return nil }
        }
        guard !(board[0..<8] + board[56..<64]).contains(where: { $0 == "p" || $0 == "P" }) else { return nil }

        let toMove: Side = parts.count > 1 && parts[1].lowercased() == "b" ? .black : .white
        let claimed = parts.count > 2 ? parts[2] : "KQkq"
        let homes: [(right: Character, king: Int, rook: Int)] = [("K", 4, 7), ("Q", 4, 0), ("k", 60, 63), ("q", 60, 56)]
        let rights = homes.filter {
            claimed.contains($0.right) && board[$0.king] == ($0.right.isUppercase ? "K" : "k") && board[$0.rook] == ($0.right.isUppercase ? "R" : "r")
        }.map { String($0.right) }.joined()
        var passant = "-"
        if parts.count > 3, parts[3].count == 2, let file = "abcdefgh".firstIndex(of: parts[3].first!), parts[3].last == (toMove == .white ? "6" : "3") {
            _ = file
            passant = parts[3]
        }
        let halfMoves = parts.count > 4 ? min(max(Int(parts[4]) ?? 0, 0), 99) : 0
        let number = parts.count > 5 ? min(max(Int(parts[5]) ?? 1, 1), 999) : 1
        let tail = "\(rights.isEmpty ? "-" : rights) \(passant) \(halfMoves) \(number)"
        // The side that has just moved can't have left its king in check.
        guard Stockfish.isInCheck("\(placement) \(toMove == .white ? "b" : "w") - - 0 1") == false else { return nil }
        self.board = board
        self.toMove = toMove
        fen = "\(placement) \(toMove == .white ? "w" : "b") \(tail)"
    }

    /// Moves as "e2e4" and "e7e8q".
    public var legalMoves: [String] { Stockfish.legalMoves(fen) }

    public var isInCheck: Bool { Stockfish.isInCheck(fen) == true }

    public func after(_ move: String) -> ChessPosition? {
        Stockfish.after(fen, move).flatMap { ChessPosition(fen: $0) }
    }

    public func after(_ moves: [String]) -> ChessPosition? {
        var position = self
        for move in moves {
            guard let next = position.after(move) else { return nil }
            position = next
        }
        return position
    }

    public enum Ending: Sendable, Equatable {
        case checkmate(winner: Side)
        case stalemate
        /// Neither side has enough left to win.
        case tooFewPieces
    }

    public var ending: Ending? {
        if legalMoves.isEmpty { return isInCheck ? .checkmate(winner: toMove.other) : .stalemate }
        let others = board.compactMap { $0 }.filter { !"kK".contains($0) }
        return others.isEmpty || (others.count == 1 && "bBnN".contains(others[0])) ? .tooFewPieces : nil
    }

    /// Which side stands on each square: what can be seen without telling the pieces apart.
    public var sides: [Side?] { board.map { $0.map { $0.isUppercase ? .white : .black } } }

    /// "e2" for 12.
    public static func name(of square: Int) -> String { "\(Array("abcdefgh")[square % 8])\(square / 8 + 1)" }

    /// 12 for "e2".
    public static func square(named name: Substring) -> Int? {
        guard name.count == 2, let file = "abcdefgh".firstIndex(of: name.first!), let rank = name.last!.wholeNumberValue, (1...8).contains(rank) else { return nil }
        return (rank - 1) * 8 + "abcdefgh".distance(from: "abcdefgh".startIndex, to: file)
    }
}

/// The door to Stockfish. It has one of everything, so callers take turns.
public enum Stockfish {
    private static let lock = NSLock()

    static func legalMoves(_ fen: String) -> [String] {
        text(4096) { yq_chess_legal(fen, $0, $1) }?.split(separator: " ").map(String.init) ?? []
    }

    static func after(_ fen: String, _ move: String) -> String? {
        text(128) { yq_chess_after(fen, move, $0, $1) }
    }

    static func isInCheck(_ fen: String) -> Bool? {
        let answer = lock.withLock { yq_chess_in_check(fen) }
        return answer < 0 ? nil : answer == 1
    }

    /// The best move for the side to move after `moves` were played from `start`. The moves matter: they
    /// tell a repetition, which is a draw. Runs off the caller's thread. `skill` is 0 to 20.
    public static func bestMove(from start: ChessPosition, moves: [String] = [], seconds: Double = 1, skill: Int = 20) async -> String? {
        await withCheckedContinuation { done in
            DispatchQueue.global(qos: .userInitiated).async {
                done.resume(returning: text(16) {
                    yq_chess_best(start.fen, moves.joined(separator: " "), Int32(seconds * 1000), Int32(skill), $0, $1)
                })
            }
        }
    }

    private static func text(_ size: Int, _ fill: (UnsafeMutablePointer<CChar>, Int32) -> Int32) -> String? {
        lock.withLock {
            var buffer = [CChar](repeating: 0, count: size)
            let failed = buffer.withUnsafeMutableBufferPointer { fill($0.baseAddress!, Int32(size)) }
            guard failed == 0 else { return nil }
            return String(decoding: buffer.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)
        }
    }
}
