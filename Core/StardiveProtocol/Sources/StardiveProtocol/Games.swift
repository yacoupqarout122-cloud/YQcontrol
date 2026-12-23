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
    /// When this finger comes down, in seconds from the beginning, and how long it stays; nil: to the end.
    public var start: Double
    public var seconds: Double?

    public init(fromX: Double, fromY: Double, toX: Double, toY: Double, start: Double = 0, seconds: Double? = nil) {
        self.fromX = fromX
        self.fromY = fromY
        self.toX = toX
        self.toY = toY
        self.start = start
        self.seconds = seconds
    }
}

/// A board made of equal cells, in points.
public struct GameGrid: Sendable, Equatable {
    public var area: ScreenArea
    public var columns: Int
    public var rows: Int

    public init(area: ScreenArea, columns: Int, rows: Int) {
        self.area = area
        self.columns = columns
        self.rows = rows
    }

    /// The middle of a cell, counted from 1 at the top left; nil for one that isn't there.
    public func centre(column: Int, row: Int) -> (x: Double, y: Double)? {
        guard (1...max(1, columns)).contains(column), (1...max(1, rows)).contains(row), columns > 0, rows > 0 else { return nil }
        return (area.left + (Double(column) - 0.5) * (area.right - area.left) / Double(columns),
                area.top + (Double(row) - 0.5) * (area.bottom - area.top) / Double(rows))
    }
}

/// A control that is always at the same place in a game, such as its jump button, in points.
public struct GameControl: Sendable, Equatable, Codable {
    public var name: String
    public var x: Double
    public var y: Double

    public init(name: String, x: Double, y: Double) {
        self.name = name
        self.x = x
        self.y = y
    }
}

/// What the AI is told while it plays a game.
public struct GameContext: Sendable, Equatable {
    public var name: String
    /// What was learned about this game, today or before.
    public var notes: [String]
    /// What the latest moves did to the picture, in a few words; empty at the start.
    public var effect: String
    /// Where its fixed controls are on a screen of this shape.
    public var controls: [GameControl]
    /// The board, once the AI has said where it is.
    public var grid: GameGrid?
    /// Whether a finger that was put down stays there while the next actions happen.
    public var goesOn: Bool

    public init(name: String, notes: [String] = [], effect: String = "", controls: [GameControl] = [], grid: GameGrid? = nil, goesOn: Bool = false) {
        self.name = name
        self.notes = notes
        self.effect = effect
        self.controls = controls
        self.grid = grid
        self.goesOn = goesOn
    }
}
