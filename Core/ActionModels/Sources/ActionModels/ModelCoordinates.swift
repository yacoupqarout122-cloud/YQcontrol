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
        default:
            return action
        }
    }
}
