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

/// Finds a chess board in a picture and tells which side stands on each square. It doesn't tell the
/// pieces apart: together with the rules, the sides are enough to know which move was played.
public enum ChessVision {
    /// The board, or nil when there is none to be seen.
    public static func findBoard(in image: BoardImage) -> BoardFrame? {
        image.withPixels { pixels in
            let width = pixels.width, height = pixels.height
            guard width >= 160, height >= 160 else { return nil }
            // How much the colour jumps at each column: the lines between squares stand out.
            var jumps = [Double](repeating: 0, count: width)
            for x in 1..<(width - 1) {
                var sum = 0
                for y in stride(from: 0, to: height, by: 3) { sum += min(Pixels.distance(pixels.at(x + 1, y), pixels.at(x - 1, y)), 90) }
                jumps[x] = Double(sum) / Double((height + 2) / 3)
            }
            let columns = widened(jumps)
            var best = (score: -Double.infinity, x: 0.0, step: 0.0)
            var step = Double(width) * 0.8 / 8
            while step <= Double(width) / 8 + 0.01 {
                let found = grid(in: columns, step: step)
                if found.score > best.score { best = (found.score, found.start, step) }
                step += 0.25
            }
            step = best.step
            let left = max(0, Int(best.x)), right = min(width, Int(best.x + 8 * step))
            guard right - left > 100 else { return nil }
            jumps = [Double](repeating: 0, count: height)
            for y in 1..<(height - 1) {
                var sum = 0, count = 0
                for x in stride(from: left, to: right, by: 3) {
                    sum += min(Pixels.distance(pixels.at(x, y + 1), pixels.at(x, y - 1)), 90)
                    count += 1
                }
                jumps[y] = Double(sum) / Double(count)
            }
            let top = grid(in: widened(jumps), step: step).start
            // The edge of the board is a line too, so the grid may be off by whole squares.
            var chosen: (squares: Int, off: Int, frame: BoardFrame)?
            for across in -1...1 {
                for down in -2...2 {
                    let frame = BoardFrame(x: best.x + Double(across) * step, y: top + Double(down) * step, cellWidth: step, cellHeight: step, columns: 8, rows: 8)
                    let squares = chequered(pixels, frame), off = abs(across) + abs(down)
                    if chosen == nil || squares > chosen!.squares || (squares == chosen!.squares && off < chosen!.off) { chosen = (squares, off, frame) }
                }
            }
            guard let chosen, chosen.squares >= 56 else { return nil }
            return chosen.frame
        }
    }

    /// Whether a board found earlier is still there.
    public static func isThere(_ frame: BoardFrame, in image: BoardImage) -> Bool {
        image.withPixels { chequered($0, frame) } >= 54
    }

    /// The side on each square, from the top left of the picture, row by row; nil for an empty one.
    public static func read(_ image: BoardImage, _ frame: BoardFrame) -> [Side?] {
        image.withPixels { pixels in
            (0..<64).map { cell in
                side(pixels, frame.x + Double(cell % 8) * frame.cellWidth, frame.y + Double(cell / 8) * frame.cellHeight, frame.cellWidth)
            }
        }
    }

    // MARK: - Finding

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

    /// How many squares are light or dark as on a chess board, or -1 when they hardly differ.
    private static func chequered(_ pixels: Pixels, _ frame: BoardFrame) -> Int {
        guard frame.x >= -1, frame.y >= 0, frame.x + 8 * frame.cellWidth <= Double(pixels.width) + 1,
              frame.y + 8 * frame.cellHeight <= Double(pixels.height) else { return -1 }
        var light: [Int] = [], dark: [Int] = []
        for cell in 0..<64 {
            let value = Pixels.brightness(pixels.ground(max(0, frame.x + Double(cell % 8) * frame.cellWidth), frame.y + Double(cell / 8) * frame.cellHeight,
                                                        frame.cellWidth, frame.cellHeight))
            if (cell % 8 + cell / 8) % 2 == 0 { light.append(value) } else { dark.append(value) }
        }
        let a = light.sorted()[16], b = dark.sorted()[16]
        guard a - b >= 18 else { return -1 }
        let middle = (a + b) / 2
        return light.filter { $0 > middle }.count + dark.filter { $0 <= middle }.count
    }

    // MARK: - Reading

    private static func side(_ pixels: Pixels, _ x: Double, _ y: Double, _ size: Double) -> Side? {
        let ground = pixels.ground(max(0, x), y, size, size)
        let left = max(0, Int(x + 0.12 * size)), right = min(pixels.width, Int(x + 0.88 * size))
        let top = max(0, Int(y + 0.12 * size)), bottom = min(pixels.height, Int(y + 0.88 * size))
        let columns = right - left, rows = bottom - top
        guard columns > 8, rows > 8 else { return nil }
        var isGround = [Bool](repeating: false, count: columns * rows)
        var covered = 0, first = -1, last = -1
        for row in 0..<rows {
            var inRow = 0
            for column in 0..<columns {
                let difference = Pixels.distance(pixels.at(left + column, top + row), ground)
                if difference > 66 { inRow += 1 }
                isGround[row * columns + column] = difference <= 44
            }
            covered += inRow
            if Double(inRow) > 0.1 * Double(columns) {
                if first < 0 { first = row }
                last = row
            }
        }
        // The dot that marks a possible move is smaller than any piece.
        guard first >= 0, Double(last - first + 1) >= 0.55 * Double(rows), Double(covered) >= 0.07 * Double(columns * rows) else { return nil }

        // What the ground reaches from the edge is outside the piece. The rest, without its outline, is
        // the piece: white pieces have a dark outline and may be as light inside as the square.
        var isOutside = [Bool](repeating: false, count: columns * rows)
        var open: [Int] = []
        func reach(_ index: Int) {
            guard isGround[index], !isOutside[index] else { return }
            isOutside[index] = true
            open.append(index)
        }
        for column in 0..<columns { reach(column); reach((rows - 1) * columns + column) }
        for row in 0..<rows { reach(row * columns); reach(row * columns + columns - 1) }
        while let index = open.popLast() {
            let column = index % columns, row = index / columns
            if column > 0 { reach(index - 1) }
            if column < columns - 1 { reach(index + 1) }
            if row > 0 { reach(index - columns) }
            if row < rows - 1 { reach(index + columns) }
        }
        var inside = isOutside.map { !$0 }
        for _ in 0..<2 {
            var smaller = [Bool](repeating: false, count: inside.count), count = 0
            for row in 1..<(rows - 1) {
                for column in 1..<(columns - 1) {
                    let i = row * columns + column
                    if inside[i], inside[i - 1], inside[i + 1], inside[i - columns], inside[i + columns] { smaller[i] = true; count += 1 }
                }
            }
            if count < 12 { break }
            inside = smaller
        }
        var dark = 0, all = 0
        for index in inside.indices where inside[index] {
            all += 1
            if Pixels.brightness(pixels.at(left + index % columns, top + index / columns)) < 118 { dark += 1 }
        }
        return Double(dark) > 0.56 * Double(max(1, all)) ? .black : .white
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
