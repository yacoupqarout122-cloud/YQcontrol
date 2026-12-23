// Added for YQcontrol (2026).

import Foundation

/// A picture of the screen as red, green and blue bytes, row by row.
public struct BoardImage: Sendable, Equatable {
    public let width: Int
    public let height: Int
    public let rgb: [UInt8]

    public init?(width: Int, height: Int, rgb: [UInt8]) {
        guard width > 0, height > 0, rgb.count == width * height * 3 else { return nil }
        self.width = width
        self.height = height
        self.rgb = rgb
    }
}

/// Where a board is, in the pixels of a picture.
public struct BoardFrame: Sendable, Equatable {
    public var x: Double
    public var y: Double
    public var cellWidth: Double
    public var cellHeight: Double
    public var columns: Int
    public var rows: Int

    public init(x: Double, y: Double, cellWidth: Double, cellHeight: Double, columns: Int, rows: Int) {
        self.x = x
        self.y = y
        self.cellWidth = cellWidth
        self.cellHeight = cellHeight
        self.columns = columns
        self.rows = rows
    }

    /// The middle of a cell, counted from the top left, row by row.
    public func centre(of cell: Int) -> (x: Double, y: Double) {
        (x + (Double(cell % columns) + 0.5) * cellWidth, y + (Double(cell / columns) + 0.5) * cellHeight)
    }
}

/// The pixels while they are being looked at.
struct Pixels {
    let base: UnsafePointer<UInt8>
    let width: Int
    let height: Int

    @inline(__always) func at(_ x: Int, _ y: Int) -> (r: Int, g: Int, b: Int) {
        let i = (y * width + x) * 3
        return (Int(base[i]), Int(base[i + 1]), Int(base[i + 2]))
    }

    /// How different two colours are, 0 to 765.
    @inline(__always) static func distance(_ a: (r: Int, g: Int, b: Int), _ b: (r: Int, g: Int, b: Int)) -> Int {
        abs(a.r - b.r) + abs(a.g - b.g) + abs(a.b - b.b)
    }

    @inline(__always) static func brightness(_ c: (r: Int, g: Int, b: Int)) -> Int { (c.r * 30 + c.g * 59 + c.b * 11) / 100 }

    /// The ground colour of a cell: the middle value of small spots in its four corners, where no piece is.
    func ground(_ x: Double, _ y: Double, _ width: Double, _ height: Double) -> (r: Int, g: Int, b: Int) {
        var spots: [(r: Int, g: Int, b: Int)] = []
        for across in [0.09, 0.91] {
            for down in [0.09, 0.91] {
                let px = Int(x + across * width), py = Int(y + down * height)
                var sum = (r: 0, g: 0, b: 0), count = 0
                for row in max(0, py - 1)...max(0, py + 1) where row < self.height {
                    for column in max(0, px - 1)...max(0, px + 1) where column < self.width {
                        let c = at(column, row)
                        sum = (sum.r + c.r, sum.g + c.g, sum.b + c.b)
                        count += 1
                    }
                }
                if count > 0 { spots.append((sum.r / count, sum.g / count, sum.b / count)) }
            }
        }
        guard !spots.isEmpty else { return (0, 0, 0) }
        func middle(_ values: [Int]) -> Int {
            let sorted = values.sorted()
            return (sorted[(sorted.count - 1) / 2] + sorted[sorted.count / 2]) / 2
        }
        return (middle(spots.map(\.r)), middle(spots.map(\.g)), middle(spots.map(\.b)))
    }
}

extension BoardImage {
    func withPixels<T>(_ body: (Pixels) -> T) -> T {
        rgb.withUnsafeBufferPointer { body(Pixels(base: $0.baseAddress!, width: width, height: height)) }
    }
}

/// What a picture shows on a chess board, from its top left, row by row.
public struct BoardReading: Sendable, Equatable {
    /// The pieces as in a FEN, nil for an empty square.
    public var pieces: [Character?]
    /// The squares whose ground looks different from the others: most apps mark the last move this way.
    /// The clearest ones come first.
    public var marked: [Int]

    public init(pieces: [Character?], marked: [Int] = []) {
        self.pieces = pieces
        self.marked = marked
    }

    /// Which side stands on each square.
    public var sides: [Side?] { pieces.map { $0.map { $0.isUppercase ? .white : .black } } }
}

/// Finds a chess board in a picture and reads what stands on it.
public enum ChessVision {
    /// The board, or nil when there is none to be seen. It may be as narrow as half the screen.
    public static func findBoard(in image: BoardImage) -> BoardFrame? {
        image.withPixels { pixels in
            let width = pixels.width, height = pixels.height, most = Double(min(width, height)) / 8
            guard width >= 160, height >= 160 else { return nil }
            // How much the colour jumps at each column: the lines between squares stand out.
            let columns = widened(jumps(across: pixels, from: 0, to: height, every: 3))
            var candidates: [(score: Double, x: Double, step: Double)] = []
            var step = most / 2
            while step <= most + 0.01 {
                let found = grid(in: columns, step: step)
                candidates.append((found.score, found.start, step))
                step += 0.25
            }
            candidates.sort { $0.score > $1.score }
            var kept: [(score: Double, x: Double, step: Double)] = []
            for candidate in candidates where kept.count < 8 {
                if kept.allSatisfy({ abs($0.step - candidate.step) > 0.9 || abs($0.x - candidate.x) > candidate.step / 2 }) { kept.append(candidate) }
            }
            var best: (squares: Int, off: Int, frame: BoardFrame)?
            for candidate in kept {
                let step = candidate.step
                let left = max(0, Int(candidate.x)), right = min(width, Int(candidate.x + 8 * step))
                guard right - left > 80, 8 * step <= Double(height) else { continue }
                let top = grid(in: widened(jumps(down: pixels, from: left, to: right, every: 3)), step: step).start
                // The edge of the board is a line too, so the grid may be off by whole squares.
                var chosen: (squares: Int, off: Int, frame: BoardFrame)?
                for across in -1...1 {
                    for down in -2...2 {
                        let frame = BoardFrame(x: candidate.x + Double(across) * step, y: top + Double(down) * step, cellWidth: step, cellHeight: step, columns: 8, rows: 8)
                        let squares = chequered(pixels, frame), off = abs(across) + abs(down)
                        if chosen == nil || squares > chosen!.squares || (squares == chosen!.squares && off < chosen!.off) { chosen = (squares, off, frame) }
                    }
                }
                if let chosen, best == nil || chosen.squares > best!.squares { best = chosen }
                if let best, best.squares >= 62 { break }
            }
            guard let best, best.squares >= 56 else { return nil }
            let exact = refined(best.frame, pixels, most: most)
            return chequered(pixels, exact) >= best.squares - 1 ? exact : best.frame
        }
    }

    /// Whether a board found earlier is still there.
    public static func isThere(_ frame: BoardFrame, in image: BoardImage) -> Bool {
        image.withPixels { chequered($0, frame) } >= 54
    }

    /// What stands on each square.
    public static func read(_ image: BoardImage, _ frame: BoardFrame) -> BoardReading {
        BoardReading(pieces: PieceReader.pieces(from: PieceReader.scores(image, frame)), marked: marked(image, frame))
    }

    // MARK: - Finding

    /// The mean jump of the colour at each column, or at each row.
    private static func jumps(across pixels: Pixels, from top: Int, to bottom: Int, every: Int) -> [Double] {
        var jumps = [Double](repeating: 0, count: pixels.width)
        for x in 1..<(pixels.width - 1) {
            var sum = 0, count = 0
            for y in stride(from: top, to: bottom, by: every) {
                sum += min(Pixels.distance(pixels.at(x + 1, y), pixels.at(x - 1, y)), 90)
                count += 1
            }
            jumps[x] = Double(sum) / Double(max(1, count))
        }
        return jumps
    }

    private static func jumps(down pixels: Pixels, from left: Int, to right: Int, every: Int) -> [Double] {
        var jumps = [Double](repeating: 0, count: pixels.height)
        for y in 1..<(pixels.height - 1) {
            var sum = 0, count = 0
            for x in stride(from: left, to: right, by: every) {
                sum += min(Pixels.distance(pixels.at(x, y + 1), pixels.at(x, y - 1)), 90)
                count += 1
            }
            jumps[y] = Double(sum) / Double(max(1, count))
        }
        return jumps
    }

    private static func widened(_ values: [Double]) -> [Double] {
        values.indices.map { max(values[$0], $0 > 0 ? values[$0 - 1] : 0, $0 + 1 < values.count ? values[$0 + 1] : 0) }
    }

    /// The start of eight steps whose seven inner lines stand out most from the middles between them.
    private static func grid(in profile: [Double], step: Double) -> (score: Double, start: Double) {
        var best = (score: -Double.infinity, start: 0.0)
        var start = 0.0
        let last = Double(profile.count) - 8 * step + 0.01
        while start <= last {
            var score = 0.0
            for line in 1...7 { score += profile[min(profile.count - 1, Int((start + Double(line) * step).rounded()))] }
            for middle in 0...7 { score -= profile[min(profile.count - 1, Int((start + (Double(middle) + 0.5) * step).rounded()))] * 7 / 8 }
            if score > best.score { best = (score, start) }
            start += 0.5
        }
        return best
    }

    /// The same board to a fraction of a pixel.
    private static func refined(_ frame: BoardFrame, _ pixels: Pixels, most: Double) -> BoardFrame {
        let size = 8 * frame.cellWidth
        let left = max(0, Int(frame.x)), right = min(pixels.width, Int(frame.x + size))
        let top = max(0, Int(frame.y)), bottom = min(pixels.height, Int(frame.y + size))
        func smooth(_ v: [Double]) -> [Double] {
            v.indices.map { ($0 > 0 ? v[$0 - 1] : 0) / 4 + v[$0] / 2 + ($0 + 1 < v.count ? v[$0 + 1] : 0) / 4 }
        }
        let columns = smooth(jumps(across: pixels, from: top, to: bottom, every: 2)), rows = smooth(jumps(down: pixels, from: left, to: right, every: 2))
        func fit(_ profile: [Double], _ start: Double, _ step: Double) -> (score: Double, start: Double) {
            var best = (score: -Double.infinity, start: start)
            // The middle of the board stays where it is while the step changes.
            let middle = start + 4 * (frame.cellWidth - step)
            for quarter in -16...16 {
                let from = middle + Double(quarter) / 4
                var score = 0.0
                for line in 1...7 {
                    let place = min(max(from + Double(line) * step, 0), Double(profile.count - 2)), low = Int(place)
                    score += profile[low] + (profile[low + 1] - profile[low]) * (place - Double(low))
                }
                if score > best.score { best = (score, from) }
            }
            return best
        }
        var best = (score: -Double.infinity, frame: frame)
        for tenth in -10...10 {
            let step = frame.cellWidth + Double(tenth) / 10
            guard step <= most + 0.02 else { break }
            let across = fit(columns, frame.x, step), down = fit(rows, frame.y, step)
            if across.score + down.score > best.score {
                // A jump is measured between the neighbours of a pixel: the line is half a pixel further.
                best = (across.score + down.score, BoardFrame(x: across.start + 0.5, y: down.start + 0.5, cellWidth: step, cellHeight: step, columns: 8, rows: 8))
            }
        }
        return best.frame
    }

    /// How many squares are light or dark as on a chess board, or -1 when they hardly differ.
    private static func chequered(_ pixels: Pixels, _ frame: BoardFrame) -> Int {
        guard frame.x >= -1.5, frame.y >= -0.5, frame.x + 8 * frame.cellWidth <= Double(pixels.width) + 1.5,
              frame.y + 8 * frame.cellHeight <= Double(pixels.height) + 0.5 else { return -1 }
        var light: [Int] = [], dark: [Int] = []
        for (cell, ground) in grounds(pixels, frame).enumerated() {
            if (cell % 8 + cell / 8) % 2 == 0 { light.append(Pixels.brightness(ground)) } else { dark.append(Pixels.brightness(ground)) }
        }
        let a = light.sorted()[16], b = dark.sorted()[16]
        guard a - b >= 18 else { return -1 }
        let middle = (a + b) / 2
        return light.filter { $0 > middle }.count + dark.filter { $0 <= middle }.count
    }

    private static func grounds(_ pixels: Pixels, _ frame: BoardFrame) -> [(r: Int, g: Int, b: Int)] {
        (0..<64).map { cell in
            pixels.ground(max(0, frame.x + Double(cell % 8) * frame.cellWidth), max(0, frame.y + Double(cell / 8) * frame.cellHeight), frame.cellWidth, frame.cellHeight)
        }
    }

    // MARK: - Reading

    /// The squares whose ground differs from that of the others of their colour.
    private static func marked(_ image: BoardImage, _ frame: BoardFrame) -> [Int] {
        image.withPixels { pixels in
            let grounds = grounds(pixels, frame)
            var found: [(cell: Int, distance: Int)] = []
            for colour in 0...1 {
                let cells = (0..<64).filter { ($0 % 8 + $0 / 8) % 2 == colour }
                func middle(_ values: [Int]) -> Int { values.sorted()[values.count / 2] }
                let usual = (r: middle(cells.map { grounds[$0].r }), g: middle(cells.map { grounds[$0].g }), b: middle(cells.map { grounds[$0].b }))
                let distances = cells.map { Pixels.distance(grounds[$0], usual) }
                // Boards that look like wood or marble differ everywhere a little.
                let least = max(40, 4 * middle(distances))
                for (cell, distance) in zip(cells, distances) where distance > least { found.append((cell, distance)) }
            }
            return found.sorted { $0.distance > $1.distance }.map(\.cell)
        }
    }
}

/// Watches the cells of a simple board, such as noughts and crosses, for changes.
public enum GridVision {
    /// The cells that look different in two pictures of the same board.
    public static func changes(from before: BoardImage, to after: BoardImage, _ frame: BoardFrame) -> [Int] {
        guard before.width == after.width, before.height == after.height else { return [] }
        return before.withPixels { old in
            after.withPixels { new in
                (0..<(frame.columns * frame.rows)).filter { cell in
                    var changed = 0, all = 0
                    each(new, frame, cell) { x, y in
                        all += 1
                        if Pixels.distance(old.at(x, y), new.at(x, y)) > 90 { changed += 1 }
                    }
                    return all > 0 && Double(changed) > 0.05 * Double(all)
                }
            }
        }
    }

    /// How much of each cell is drawn on, 0 to 1.
    public static func ink(in image: BoardImage, _ frame: BoardFrame) -> [Double] {
        image.withPixels { pixels in
            (0..<(frame.columns * frame.rows)).map { cell in
                let x = frame.x + Double(cell % frame.columns) * frame.cellWidth, y = frame.y + Double(cell / frame.columns) * frame.cellHeight
                let ground = pixels.ground(max(0, x + 0.06 * frame.cellWidth), max(0, y + 0.06 * frame.cellHeight), 0.88 * frame.cellWidth, 0.88 * frame.cellHeight)
                var drawn = 0, all = 0
                each(pixels, frame, cell) { x, y in
                    all += 1
                    if Pixels.distance(pixels.at(x, y), ground) > 80 { drawn += 1 }
                }
                return all > 0 ? Double(drawn) / Double(all) : 0
            }
        }
    }

    /// The same grid with its edges moved onto the lines of the picture, when there are clear ones nearby.
    /// An AI tells where a board is to within some points; this makes a tap hit the middle of its cell.
    public static func onLines(_ frame: BoardFrame, in image: BoardImage) -> BoardFrame {
        image.withPixels { pixels in
            let left = max(0, Int(frame.x)), right = min(pixels.width, Int(frame.x + frame.cellWidth * Double(frame.columns)))
            let top = max(0, Int(frame.y)), bottom = min(pixels.height, Int(frame.y + frame.cellHeight * Double(frame.rows)))
            guard right - left > 20, bottom - top > 20 else { return frame }
            var across = [Double](repeating: 0, count: pixels.width), down = [Double](repeating: 0, count: pixels.height)
            for x in 1..<(pixels.width - 1) {
                for y in stride(from: top, to: bottom, by: 2) { across[x] += Double(min(Pixels.distance(pixels.at(x + 1, y), pixels.at(x - 1, y)), 90)) }
                across[x] /= Double((bottom - top + 1) / 2)
            }
            for y in 1..<(pixels.height - 1) {
                for x in stride(from: left, to: right, by: 2) { down[y] += Double(min(Pixels.distance(pixels.at(x, y + 1), pixels.at(x, y - 1)), 90)) }
                down[y] /= Double((right - left + 1) / 2)
            }
            var exact = frame
            if let found = fit(across, start: frame.x, cell: frame.cellWidth, count: frame.columns) { (exact.x, exact.cellWidth) = found }
            if let found = fit(down, start: frame.y, cell: frame.cellHeight, count: frame.rows) { (exact.y, exact.cellHeight) = found }
            return exact
        }
    }

    /// Where `count` cells fit best on lines, within half a cell and a tenth of their size, or nil when no
    /// lines stand out there.
    private static func fit(_ jumps: [Double], start: Double, cell: Double, count: Int) -> (Double, Double)? {
        guard cell >= 10, count >= 2 else { return nil }
        // Cells may have a gap between them, with a line on each side of it: anywhere near its middle both count.
        let reach = max(2, Int(cell * 0.14))
        let blurred = jumps.indices.map { place -> Double in
            var sum = 0.0
            for off in -reach...reach where jumps.indices.contains(place + off) { sum += jumps[place + off] }
            return sum / 2
        }
        func value(_ place: Double) -> Double {
            let place = min(max(place, 0), Double(blurred.count - 2)), low = Int(place)
            return blurred[low] + (blurred[low + 1] - blurred[low]) * (place - Double(low))
        }
        let middle = start + cell * Double(count) / 2
        var tried: [(score: Double, on: Double, off: Double, shift: Double, cell: Double)] = []
        for percent in stride(from: -10.0, through: 10, by: 0.25) {
            let size = cell * (1 + percent / 100)
            for shift in stride(from: -cell * 0.45, through: cell * 0.45, by: 0.5) {
                let from = middle + shift - size * Double(count) / 2
                var on = 0.0, off = 0.0
                for line in 1..<count { on += value(from + Double(line) * size) }
                for half in 0..<count { off += value(from + (Double(half) + 0.5) * size) }
                on /= Double(count - 1)
                off /= Double(count)
                tried.append((on - off, on, off, shift, size))
            }
        }
        // Of two places that fit alike, the one nearer to where the board was said to be.
        guard let best = tried.max(by: { $0.score * (1 - 0.1 * abs($0.shift) / cell) < $1.score * (1 - 0.1 * abs($1.shift) / cell) }),
              best.on > 8, best.on > best.off * 1.6 else { return nil }
        // A whole range fits as well as the best; the truth is in its middle.
        let alike = tried.filter { $0.score >= best.score * 0.97 && abs($0.shift - best.shift) <= Double(2 * reach) }
        let shift = alike.reduce(0) { $0 + $1.shift } / Double(alike.count), size = alike.reduce(0) { $0 + $1.cell } / Double(alike.count)
        return (middle + shift - size * Double(count) / 2, size)
    }

    /// The colour in the middle of each cell.
    public static func colours(in image: BoardImage, _ frame: BoardFrame) -> [(r: Int, g: Int, b: Int)] {
        image.withPixels { pixels in
            (0..<(frame.columns * frame.rows)).map { cell in
                let centre = frame.centre(of: cell)
                let reach = 0.18 * min(frame.cellWidth, frame.cellHeight)
                var sum = (r: 0, g: 0, b: 0), count = 0
                for y in max(0, Int(centre.y - reach))...max(0, Int(centre.y + reach)) where y < pixels.height {
                    for x in max(0, Int(centre.x - reach))...max(0, Int(centre.x + reach)) where x < pixels.width {
                        let c = pixels.at(x, y)
                        sum = (sum.r + c.r, sum.g + c.g, sum.b + c.b)
                        count += 1
                    }
                }
                return count > 0 ? (sum.r / count, sum.g / count, sum.b / count) : (0, 0, 0)
            }
        }
    }

    private static func each(_ pixels: Pixels, _ frame: BoardFrame, _ cell: Int, _ body: (Int, Int) -> Void) {
        let x = frame.x + Double(cell % frame.columns) * frame.cellWidth, y = frame.y + Double(cell / frame.columns) * frame.cellHeight
        let left = max(0, Int(x + 0.2 * frame.cellWidth)), right = min(pixels.width, Int(x + 0.8 * frame.cellWidth))
        let top = max(0, Int(y + 0.2 * frame.cellHeight)), bottom = min(pixels.height, Int(y + 0.8 * frame.cellHeight))
        guard left < right, top < bottom else { return }
        for row in stride(from: top, to: bottom, by: 2) {
            for column in stride(from: left, to: right, by: 2) { body(column, row) }
        }
    }
}

/// Tells what moves did to a picture.
public enum PictureChange {
    /// The share of the picture that looks different, 0 to 1, and where most of it is. The top edge is
    /// left out: the clock and this assistant's own status are there.
    public static func between(_ before: BoardImage, _ after: BoardImage) -> (share: Double, place: String) {
        guard before.width == after.width, before.height == after.height else { return (1, "everywhere") }
        return before.withPixels { old in
            after.withPixels { new in
                var counts = [Int](repeating: 0, count: 9), all = 0
                let top = old.height > old.width ? old.height / 14 : 0
                for y in stride(from: top, to: old.height, by: 4) {
                    for x in stride(from: 0, to: old.width, by: 4) {
                        all += 1
                        if Pixels.distance(old.at(x, y), new.at(x, y)) > 70 { counts[min(y * 3 / old.height, 2) * 3 + min(x * 3 / old.width, 2)] += 1 }
                    }
                }
                let changed = counts.reduce(0, +)
                guard changed > 0, let most = counts.indices.max(by: { counts[$0] < counts[$1] }) else { return (0, "") }
                let names = ["top left", "top", "top right", "left", "middle", "right", "bottom left", "bottom", "bottom right"]
                return (Double(changed) / Double(all), counts[most] * 2 > changed ? names[most] : "everywhere")
            }
        }
    }

    /// The same in words for the AI.
    public static func describe(_ before: BoardImage, _ after: BoardImage) -> String {
        let change = between(before, after)
        switch change.share {
        case ..<0.002: return "nothing changed"
        case ..<0.03: return "a small change, \(change.place == "everywhere" ? "in several places" : "at the \(change.place)")"
        case ..<0.35: return "a clear change\(change.place == "everywhere" ? "" : ", mostly at the \(change.place)")"
        default: return "nearly the whole picture changed"
        }
    }
}
