// Added for YQcontrol (2026).

import ActionModels
import StardiveProtocol
import UIKit

/// Finds out whether an AI sees where things are, and in which space it writes positions.
///
/// Some AIs write points of the screen, others 0 to 1000 across and down, whatever they are told. Taken
/// for the wrong one, every tap in a game misses. Two targets on a picture tell which it is.
enum AimTest {
    enum Result: Equatable {
        /// It hits, this many points off on average.
        case hits(off: Int)
        /// It hits once its positions are read in this space.
        case hitsIn(ModelCoordinates, off: Int)
        case misses
    }

    static let size = CGSize(width: 440, height: 956)
    static let circle = CGPoint(x: 330, y: 250), square = CGPoint(x: 90, y: 760)
    /// Farther off than this is a miss: the size of an ordinary button.
    static let most = 30.0

    @MainActor static func picture() -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 0.7) { context in
            func fill(_ color: UIColor, _ path: UIBezierPath) { color.setFill(); path.fill() }
            func around(_ p: CGPoint, _ size: CGFloat) -> CGRect { CGRect(x: p.x - size / 2, y: p.y - size / 2, width: size, height: size) }
            fill(UIColor(white: 0.94, alpha: 1), UIBezierPath(rect: CGRect(origin: .zero, size: size)))
            fill(.systemGreen, UIBezierPath(roundedRect: CGRect(x: 60, y: 420, width: 150, height: 60), cornerRadius: 14))
            fill(.systemYellow, UIBezierPath(ovalIn: around(CGPoint(x: 120, y: 200), 54)))
            fill(.darkGray, UIBezierPath(rect: around(CGPoint(x: 340, y: 640), 46)))
            fill(.systemRed, UIBezierPath(ovalIn: around(circle, 50)))
            fill(.systemBlue, UIBezierPath(rect: around(square, 48)))
        }
    }

    static func run(_ model: ChatCompletionsActionModel) async throws -> Result {
        try await run(model, writes: model.configuration.coordinates)
    }

    static func run(_ model: any ActionModel, writes coordinates: ModelCoordinates) async throws -> Result {
        let screen = Observation(jpeg: await picture(), width: size.width, height: size.height, elements: [], appBundleID: "check")
        var taps: [CGPoint] = []
        for try await event in model.actions(for: ModelRequest(instruction: "Tap the middle of the red circle, then tap the middle of the blue square", observation: screen)) {
            guard case .action(.tapPoint(let x, let y)) = event else { continue }
            taps.append(CGPoint(x: x, y: y))
            if taps.count == 2 { break }
        }
        return judge(taps, writes: coordinates)
    }

    /// What the taps on the circle and the square, in points, say about an AI that is read as writing in `coordinates`.
    static func judge(_ taps: [CGPoint], writes coordinates: ModelCoordinates) -> Result {
        guard let first = taps.first else { return .misses }
        func off(_ read: (CGPoint) -> CGPoint) -> Double {
            var distances = [distance(read(first), circle)]
            if taps.count > 1 { distances.append(distance(read(taps[1]), square)) }
            return distances.max()!
        }
        let asRead = off { $0 }
        if asRead <= most { return .hits(off: Int(asRead.rounded())) }
        let across = size.width / 1000, down = size.height / 1000
        let other = coordinates == .points
            ? off { CGPoint(x: $0.x * across, y: $0.y * down) } : off { CGPoint(x: $0.x / across, y: $0.y / down) }
        return other <= most ? .hitsIn(coordinates == .points ? .normalized1000 : .points, off: Int(other.rounded())) : .misses
    }

    private static func distance(_ a: CGPoint, _ b: CGPoint) -> Double { hypot(a.x - b.x, a.y - b.y) }

    // MARK: - Kept

    private static let key = "aims"

    /// What was found out about an AI before, by its id; nil when it was never tested.
    static func known(_ id: String, in defaults: UserDefaults = .standard) -> ModelCoordinates? {
        switch (defaults.dictionary(forKey: key) as? [String: String])?[id] {
        case "points": .points
        case "thousand": .normalized1000
        default: nil
        }
    }

    static func keep(_ result: Result, for id: String, writes coordinates: ModelCoordinates, in defaults: UserDefaults = .standard) {
        let space: ModelCoordinates
        switch result {
        case .hits: space = coordinates
        case .hitsIn(let other, _): space = other
        // Nothing learned: a later test may do better.
        case .misses: return
        }
        var all = defaults.dictionary(forKey: key) as? [String: String] ?? [:]
        all[id] = space == .points ? "points" : "thousand"
        defaults.set(all, forKey: key)
    }
}

extension ChatCompletionsActionModel {
    /// The same AI, read the way it turned out to write.
    func aimed() -> ChatCompletionsActionModel { AimTest.known(configuration.model).map(writing) ?? self }
}
