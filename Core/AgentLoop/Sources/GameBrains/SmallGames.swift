// Added for YQcontrol (2026).

import Foundation

/// Who has a cell, seen from the player this app plays for.
public enum Owner: Sendable, Equatable {
    case me, them
    public var other: Owner { self == .me ? .them : .me }
}

/// Noughts and crosses. Cells are numbered from the top left, row by row.
public struct TicTacToe: Sendable, Equatable {
    public var cells: [Owner?]

    public init(cells: [Owner?] = Array(repeating: nil, count: 9)) { self.cells = cells }

    static let lines = [[0, 1, 2], [3, 4, 5], [6, 7, 8], [0, 3, 6], [1, 4, 7], [2, 5, 8], [0, 4, 8], [2, 4, 6]]

    public var winner: Owner? {
        for line in Self.lines { if let owner = cells[line[0]], cells[line[1]] == owner, cells[line[2]] == owner { return owner } }
        return nil
    }

    public var isFull: Bool { !cells.contains(nil) }

    /// The best cell for me, by playing every game to its end. Nil when the game is over.
    public func bestMove() -> Int? {
        guard winner == nil, !isFull else { return nil }
        guard cells.contains(where: { $0 != nil }) else { return 4 }
        // The centre, then the corners: among equals, the ones that leave the other side most to get wrong.
        let order = [4, 0, 2, 6, 8, 1, 3, 5, 7].filter { cells[$0] == nil }
        return order.map { cell in (cell, value(playing: cell, for: .me)) }.reduce(nil as (Int, Int)?) { best, next in
            best == nil || next.1 > best!.1 ? next : best
        }?.0
    }

    /// What a move leads to for the one who makes it: higher is better, sooner wins count more.
    private func value(playing cell: Int, for owner: Owner) -> Int {
        var next = self
        next.cells[cell] = owner
        let left = next.cells.filter { $0 == nil }.count
        if next.winner == owner { return 1 + left }
        if left == 0 { return 0 }
        return -(next.cells.indices.filter { next.cells[$0] == nil }.map { next.value(playing: $0, for: owner.other) }.max() ?? 0)
    }
}

/// Four in a row, seven columns and six rows. Cells are numbered from the top left, row by row.
public struct ConnectFour: Sendable, Equatable {
    public static let columns = 7, rows = 6
    public var cells: [Owner?]

    public init(cells: [Owner?] = Array(repeating: nil, count: 42)) { self.cells = cells }

    /// The cell a disc falls into; nil when the column is full.
    public func landing(in column: Int) -> Int? {
        (0..<Self.rows).reversed().map { $0 * Self.columns + column }.first { cells[$0] == nil }
    }

    /// Whether every disc rests on another one or on the bottom.
    public var isPossible: Bool {
        let mine = cells.filter { $0 == .me }.count, theirs = cells.filter { $0 == .them }.count
        return abs(mine - theirs) <= 1 && (0..<35).allSatisfy { cells[$0] == nil || cells[$0 + 7] != nil }
    }

    public var isFull: Bool { !cells.contains(nil) }

    public var winner: Owner? {
        for owner in [Owner.me, .them] where Self.wins(stones(of: owner)) { return owner }
        return nil
    }

    /// Bits column by column from the bottom, with one spare bit on top of each.
    private func stones(of owner: Owner) -> UInt64 {
        cells.indices.reduce(0) { cells[$1] == owner ? $0 | Self.bit($1) : $0 }
    }

    private static func bit(_ cell: Int) -> UInt64 { 1 << UInt64((cell % 7) * 7 + (5 - cell / 7)) }

    static func wins(_ stones: UInt64) -> Bool {
        for shift: UInt64 in [1, 7, 6, 8] {
            let pairs = stones & (stones >> shift)
            if pairs & (pairs >> (2 * shift)) != 0 { return true }
        }
        return false
    }

    /// The best column for me, looking as many moves ahead as fit in `seconds`.
    public func bestColumn(seconds: Double = 0.8) -> Int? {
        guard winner == nil, !isFull else { return nil }
        var search = Search(deadline: Date().addingTimeInterval(seconds))
        return search.best(me: stones(of: .me), all: stones(of: .me) | stones(of: .them))
    }

    private struct Search {
        let deadline: Date
        var nodes = 0
        var isLate = false
        var table = [UInt64: (depth: Int8, value: Int32, kind: Int8)]()
        static let order = [3, 2, 4, 1, 5, 0, 6]
        static let win: Int32 = 10_000

        init(deadline: Date) { self.deadline = deadline }

        static func bottom(_ column: Int) -> UInt64 { 1 << UInt64(column * 7) }
        static func canPlay(_ all: UInt64, _ column: Int) -> Bool { all & (1 << UInt64(column * 7 + 5)) == 0 }
        mutating func best(me: UInt64, all: UInt64) -> Int? {
            var order = Self.order.filter { Self.canPlay(all, $0) }
            guard var choice = order.first else { return nil }
            for depth in 1...(42 - all.nonzeroBitCount) {
                var alpha = -Self.win * 2, scores: [(column: Int, value: Int32)] = []
                for column in order {
                    let stone = Self.newStone(all, column)
                    let value = ConnectFour.wins(me | stone) ? Self.win + 42
                        : -search(me: all ^ me, all: all | stone, depth: depth - 1, alpha: -Self.win * 2, beta: -alpha)
                    if isLate { return choice }
                    scores.append((column, value))
                    alpha = max(alpha, value)
                }
                // Moves that turned out alike keep their order, which starts from the middle.
                let sorted = scores.enumerated().sorted { $0.element.value != $1.element.value ? $0.element.value > $1.element.value : $0.offset < $1.offset }
                order = sorted.map(\.element.column)
                choice = order[0]
                if abs(sorted[0].element.value) >= Self.win { break }
            }
            return choice
        }

        /// The bit of the disc that falls into `column`.
        static func newStone(_ all: UInt64, _ column: Int) -> UInt64 {
            let whole = UInt64(0x3F) << UInt64(column * 7)
            return ((all & whole) + bottom(column)) & whole
        }

        mutating func search(me: UInt64, all: UInt64, depth: Int, alpha: Int32, beta: Int32) -> Int32 {
            nodes += 1
            if nodes & 1023 == 0, Date() >= deadline { isLate = true }
            if isLate { return 0 }
            let played = all.nonzeroBitCount
            if played == 42 { return 0 }
            for column in Self.order where Self.canPlay(all, column) && ConnectFour.wins(me | Self.newStone(all, column)) {
                return Self.win + Int32(41 - played)
            }
            if depth <= 0 { return Self.judge(me, all) - Self.judge(all ^ me, all) }
            let key = me &+ all // unique for a position
            var alpha = alpha, beta = beta
            if let known = table[key], known.depth >= Int8(depth) {
                if known.kind == 0 { return known.value }
                if known.kind == 1 { alpha = max(alpha, known.value) } else { beta = min(beta, known.value) }
                if alpha >= beta { return known.value }
            }
            let start = alpha
            var best = -Self.win * 2
            for column in Self.order where Self.canPlay(all, column) {
                let value = -search(me: all ^ me, all: all | Self.newStone(all, column), depth: depth - 1, alpha: -beta, beta: -alpha)
                if isLate { return 0 }
                best = max(best, value)
                alpha = max(alpha, value)
                if alpha >= beta { break }
            }
            if table.count < 400_000 { table[key] = (Int8(depth), best, best <= start ? 2 : best >= beta ? 1 : 0) }
            return best
        }

        /// How many empty cells would complete four, plus a little for the middle column.
        static func judge(_ me: UInt64, _ all: UInt64) -> Int32 {
            let board: UInt64 = (0..<7).reduce(0) { $0 | UInt64(0x3F) << UInt64($1 * 7) }
            var spots = (me << 1) & (me << 2) & (me << 3)
            for shift: UInt64 in [7, 6, 8] {
                var pair = (me << shift) & (me << (2 * shift))
                spots |= pair & (me << (3 * shift))
                spots |= pair & (me >> shift)
                pair = (me >> shift) & (me >> (2 * shift))
                spots |= pair & (me << shift)
                spots |= pair & (me >> (3 * shift))
            }
            return Int32((spots & (board ^ all)).nonzeroBitCount) * 8 + Int32((me & (UInt64(0x3F) << 21)).nonzeroBitCount)
        }
    }
}
