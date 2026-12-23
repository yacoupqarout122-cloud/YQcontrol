// Modified for YQcontrol (2026): drags have positions too.

import StardiveProtocol

/// The space in which a model is shown positions and writes `tap_xy` points.
public enum ModelCoordinates: Sendable, Equatable {
    /// Screen points, origin top left, the space `Action.tapPoint` uses.
    case points
    /// 0 to 1000 across the screen's width and down its height. Gemini models write tap points
    /// this way whatever the prompt says, so they are shown positions this way too.
    case normalized1000

    /// A point in screen points, expressed in this space for a screen of `width` by `height`.
    func fromScreen(x: Double, y: Double, width: Double, height: Double) -> (x: Double, y: Double) {
        switch self {
        case .points: (x, y)
        case .normalized1000: (width > 0 ? x * 1000 / width : 0, height > 0 ? y * 1000 / height : 0)
        }
    }

    /// `action` with a point tap or drag written in this space converted to screen points.
    func toScreen(_ action: Action, width: Double, height: Double) -> Action {
        guard self == .normalized1000 else { return action }
        // Keep out-of-range coordinates off screen so the loop rejects them instead of tapping an edge.
        func points(_ value: Double, extent: Double) -> Double {
            let scaled = value * extent / 1000
            return (0...1000).contains(value) ? scaled.rounded() : scaled
        }
        switch action {
        case .tapPoint(let x, let y):
            return .tapPoint(x: points(x, extent: width), y: points(y, extent: height))
        case .drag(let fromX, let fromY, let toX, let toY):
            return .drag(fromX: points(fromX, extent: width), fromY: points(fromY, extent: height),
                         toX: points(toX, extent: width), toY: points(toY, extent: height))
        case .fingers(let paths, let seconds):
            return .fingers(paths.map {
                FingerPath(fromX: points($0.fromX, extent: width), fromY: points($0.fromY, extent: height),
                           toX: points($0.toX, extent: width), toY: points($0.toY, extent: height), start: $0.start, seconds: $0.seconds)
            }, seconds: seconds)
        case .control(let control):
            return .control(GameControl(name: control.name, x: points(control.x, extent: width), y: points(control.y, extent: height)))
        case .grid(let grid):
            return .grid(GameGrid(area: ScreenArea(left: points(grid.area.left, extent: width), top: points(grid.area.top, extent: height),
                                                   right: points(grid.area.right, extent: width), bottom: points(grid.area.bottom, extent: height)),
                                  columns: grid.columns, rows: grid.rows))
        case .play(let game):
            func screen(_ area: ScreenArea) -> ScreenArea {
                ScreenArea(left: points(area.left, extent: width), top: points(area.top, extent: height),
                           right: points(area.right, extent: width), bottom: points(area.bottom, extent: height))
            }
            switch game {
            case .chess, .other: return action
            case .ticTacToe(let area, let cells): return .play(.ticTacToe(screen(area), cells: cells))
            case .connectFour(let area, let cells): return .play(.connectFour(screen(area), cells: cells))
            }
        default:
            return action
        }
    }

    /// `action` with a point tap or drag in screen points converted to this space.
    func fromScreen(_ action: Action, width: Double, height: Double) -> Action {
        guard self == .normalized1000 else { return action }
        switch action {
        case .tapPoint(let x, let y):
            let point = fromScreen(x: x, y: y, width: width, height: height)
            return .tapPoint(x: point.x.rounded(), y: point.y.rounded())
        case .drag(let fromX, let fromY, let toX, let toY):
            let from = fromScreen(x: fromX, y: fromY, width: width, height: height)
            let to = fromScreen(x: toX, y: toY, width: width, height: height)
            return .drag(fromX: from.x.rounded(), fromY: from.y.rounded(), toX: to.x.rounded(), toY: to.y.rounded())
        case .fingers(let paths, let seconds):
            return .fingers(paths.map {
                let from = fromScreen(x: $0.fromX, y: $0.fromY, width: width, height: height)
                let to = fromScreen(x: $0.toX, y: $0.toY, width: width, height: height)
                return FingerPath(fromX: from.x.rounded(), fromY: from.y.rounded(), toX: to.x.rounded(), toY: to.y.rounded(), start: $0.start, seconds: $0.seconds)
            }, seconds: seconds)
        case .control(let control):
            let point = fromScreen(x: control.x, y: control.y, width: width, height: height)
            return .control(GameControl(name: control.name, x: point.x.rounded(), y: point.y.rounded()))
        case .grid(let grid):
            let from = fromScreen(x: grid.area.left, y: grid.area.top, width: width, height: height)
            let to = fromScreen(x: grid.area.right, y: grid.area.bottom, width: width, height: height)
            return .grid(GameGrid(area: ScreenArea(left: from.x.rounded(), top: from.y.rounded(), right: to.x.rounded(), bottom: to.y.rounded()),
                                  columns: grid.columns, rows: grid.rows))
        case .play(let game):
            func own(_ area: ScreenArea) -> ScreenArea {
                let from = fromScreen(x: area.left, y: area.top, width: width, height: height)
                let to = fromScreen(x: area.right, y: area.bottom, width: width, height: height)
                return ScreenArea(left: from.x.rounded(), top: from.y.rounded(), right: to.x.rounded(), bottom: to.y.rounded())
            }
            switch game {
            case .chess, .other: return action
            case .ticTacToe(let area, let cells): return .play(.ticTacToe(own(area), cells: cells))
            case .connectFour(let area, let cells): return .play(.connectFour(own(area), cells: cells))
            }
        default:
            return action
        }
    }
}
