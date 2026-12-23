// Added for YQcontrol (2026).

import CPieceReader
import Foundation

/// Tells chess pieces apart, whatever they are drawn like. A small neural network looks at each square;
/// what every chess board has in common then settles the squares it isn't sure about.
enum PieceReader {
    private static let names: [Character?] = [nil, "P", "N", "B", "R", "Q", "K", "p", "n", "b", "r", "q", "k"]
    static let kinds = 13

    /// 13 numbers for each square, the higher the likelier.
    static func scores(_ image: BoardImage, _ frame: BoardFrame) -> [Float] {
        var cells: [Double] = []
        for cell in 0..<64 {
            cells.append(frame.x + Double(cell % 8) * frame.cellWidth)
            cells.append(frame.y + Double(cell / 8) * frame.cellHeight)
            cells.append(frame.cellWidth)
            cells.append(frame.cellHeight)
        }
        var scores = [Float](repeating: 0, count: 64 * kinds)
        image.rgb.withUnsafeBufferPointer { rgb in
            yq_read_pieces(rgb.baseAddress!, Int32(image.width), Int32(image.height), cells, 64, &scores)
        }
        return scores
    }

    /// The likeliest board: one king on each side, at most eight pawns, and none on the first and last row.
    static func pieces(from scores: [Float]) -> [Character?] {
        // How likely each piece is on each square, as logarithms.
        var likely = (0..<64).map { cell -> [Float] in
            let own = Array(scores[(cell * kinds)..<((cell + 1) * kinds)]), most = own.max()!
            let all = most + log(own.reduce(0) { $0 + exp($1 - most) })
            return own.map { $0 - all }
        }
        for cell in Array(0..<8) + Array(56..<64) { for pawn in [1, 7] { likely[cell][pawn] = -99 } }
        func best(_ cell: Int, without left: Int? = nil) -> Int { (0..<kinds).filter { $0 != left }.max { likely[cell][$0] < likely[cell][$1] }! }
        var chosen = (0..<64).map { best($0) }
        for first in [1, 7] {
            let king = first + 5
            let kings = (0..<64).filter { chosen[$0] == king }
            if kings.count != 1 {
                func gain(_ cell: Int) -> Float { likely[cell][king] - likely[cell][best(cell, without: king)] }
                // A king that wasn't recognised is one of the other pieces; an empty square doesn't become one,
                // such as on a board that is being set up.
                let candidates = kings.isEmpty ? (0..<64).filter { chosen[$0] != 0 && gain($0) > -12 } : kings
                if let place = candidates.max(by: { gain($0) < gain($1) }) {
                    for cell in kings where cell != place { chosen[cell] = best(cell, without: king) }
                    chosen[place] = king
                }
            }
            let pawns = (0..<64).filter { chosen[$0] == first }
            if pawns.count > 8 {
                let doubtful = pawns.sorted { likely[$0][first] - likely[$0][best($0, without: first)] < likely[$1][first] - likely[$1][best($1, without: first)] }
                for cell in doubtful.prefix(pawns.count - 8) { chosen[cell] = best(cell, without: first) }
            }
        }
        return chosen.map { names[$0] }
    }
}
