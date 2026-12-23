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

/// A game to play. The board games have built-in engines that play them to their end, reading the board
/// from the screen themselves; any other game is played by the AI in game mode.
public enum BoardGame: Sendable, Equatable {
    /// Any game, by its name. The AI looks and plays, without the limits made for ordinary apps.
    case other(name: String)
    /// `asWhite` nil: whichever side is at the bottom. `position` is a FEN, or empty for a game that
    /// has only just begun.
    case chess(asWhite: Bool?, position: String)
    /// Nine cells from the top left: M mine, T theirs, a dot for an empty one.
    case ticTacToe(ScreenArea, cells: String)
    /// Forty-two cells from the top left, written the same way.
    case connectFour(ScreenArea, cells: String)

    public var title: String {
        switch self {
        case .other(let name): name.isEmpty ? "Game" : name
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

/// What the AI is told while it plays a game.
public struct GameContext: Sendable, Equatable {
    public var name: String
    /// What was learned about this game, today or before.
    public var notes: [String]
    /// What the latest moves did to the picture, in a few words; empty at the start.
    public var effect: String

    public init(name: String, notes: [String] = [], effect: String = "") {
        self.name = name
        self.notes = notes
        self.effect = effect
    }
}
