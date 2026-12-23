// Added for YQcontrol (2026).

import Foundation

/// A rectangle on the screen, in points.
public struct ScreenArea: Sendable, Equatable {
    public var left: Double
    public var top: Double
    public var right: Double
    public var bottom: Double

    public init(left: Double, top: Double, right: Double, bottom: Double) {
        self.left = min(left, right)
        self.top = min(top, bottom)
        self.right = max(left, right)
        self.bottom = max(top, bottom)
    }
}

/// A board game a built-in engine plays to its end, reading the board from the screen itself.
public enum BoardGame: Sendable, Equatable {
    /// `asWhite` nil: whichever side is at the bottom. `position` is a FEN, or empty for a game that
    /// has only just begun.
    case chess(asWhite: Bool?, position: String)
    /// Nine cells from the top left: M mine, T theirs, a dot for an empty one.
    case ticTacToe(ScreenArea, cells: String)
    /// Forty-two cells from the top left, written the same way.
    case connectFour(ScreenArea, cells: String)

    public var title: String {
        switch self {
        case .chess: "Chess"
        case .ticTacToe: "Tic-tac-toe"
        case .connectFour: "Connect Four"
        }
    }
}

/// One finger that goes from one point to another and stays there until the gesture ends. The two
/// points may be the same.
public struct FingerPath: Sendable, Equatable {
    public var fromX: Double
    public var fromY: Double
    public var toX: Double
    public var toY: Double

    public init(fromX: Double, fromY: Double, toX: Double, toY: Double) {
        self.fromX = fromX
        self.fromY = fromY
        self.toX = toX
        self.toY = toY
    }
}
