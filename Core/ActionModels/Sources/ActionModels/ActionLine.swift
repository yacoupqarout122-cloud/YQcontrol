// Modified for YQcontrol (2026): more actions.

import Foundation
import StardiveProtocol

/// Reads and writes one action in the line format documented on `Action`.
///
/// Parsing is tolerant of how models actually write: it ignores case, leading bullets and
/// numbering ("- ", "1. ", "2) "), Markdown backticks and asterisks, trailing punctuation,
/// "tap #12", "tap(12)", "tap <12>", "tap_xy 376, 870", "tap_xy(376, 870)", "type: ...", straight or
/// typographic quotes and backslash escapes inside them. A short note after an action, such as
/// "tap 12 (the 7 key)", is ignored, but prose that merely starts with a keyword, such as
/// "tap 12 would be the 7 key" or "Type the number", is not an action.
public enum ActionLine {
    /// Parses one line of model output, or returns nil when the line is not an action.
    ///
    /// Arguments: `tap` takes an element number of at least 1, or two numbers, which make it a
    /// point tap; `type` requires quoted text; `open`, `confirm`, `say` and `done` take quoted or
    /// bare text; `done` and `confirm` may have none; `wait` takes seconds, optionally followed by
    /// "s" or "seconds", and means 1 second when bare.
    public static func parse(_ line: String) -> Action? {
        var text = stripDecorations(Substring(line))
        let keyword = text.prefix { $0.isASCII && ($0.isLetter || $0 == "_" || $0 == "-") }
        text = text.dropFirst(keyword.count)
        guard !keyword.isEmpty, startsWithSeparator(text) else { return nil }
        var argument = text.drop { $0.isWhitespace }
        if argument.first == ":" { argument = argument.dropFirst().drop { $0.isWhitespace } }
        argument = unwrapParentheses(argument)

        switch keyword.lowercased() {
        case "tap": return tap(argument)
        case "tap_xy", "tap-xy", "tapxy": return point(argument).map { .tapPoint(x: $0.x, y: $0.y) }
        case "type": return quoted(argument).map { .type(text: $0) }
        case "enter": return isNote(argument) ? .enter : nil
        case "home": return isNote(argument) ? .home : nil
        case "swipe": return direction(argument).map { .swipe($0) }
        case "flick": return direction(argument).map { .flick($0) }
        case "double_tap", "double-tap", "doubletap": return element(argument).map { .doubleTap(element: $0) }
        case "hold", "long_press", "long-press", "longpress": return element(argument).map { .hold(element: $0) }
        case "drag": return drag(argument)
        case "stick", "joystick": return fingers(argument, count: 1)
        case "both", "two_fingers": return fingers(argument, count: 2)
        case "play": return play(argument)
        case "note": return quoted(argument).flatMap { $0.isEmpty ? nil : .note($0) }
        case "button": return control(argument)
        case "grid": return grid(argument)
        case "cell": return whole(argument, count: 2).map { .cell(column: $0[0], row: $0[1]) }
        case "move": return whole(argument, count: 4).map { .moveCell(fromColumn: $0[0], fromRow: $0[1], toColumn: $0[2], toRow: $0[3]) }
        case "back": return isNote(argument) ? .back : nil
        case "clear", "clear_text": return isNote(argument) ? .clearText : nil
        case "volume": return volume(argument)
        case "show": return panel(argument)
        case "link", "open_url", "open_link": return textArgument(argument).flatMap { $0.contains(":") ? .link(url: $0) : nil }
        case "ask": return textArgument(argument).flatMap { $0.isEmpty ? nil : .ask(question: $0) }
        case "every": return every(argument)
        case "close_apps", "close_all_apps": return isNote(argument) ? .closeApps : nil
        case "turn_off": return isNote(argument) ? .turnOff : nil
        case "open": return textArgument(argument).flatMap { $0.isEmpty ? nil : .open(app: $0) }
        case "wait": return wait(argument)
        case "confirm": return textArgument(argument).map { .confirm(what: $0) }
        case "say": return textArgument(argument).flatMap { $0.isEmpty ? nil : .say(text: $0) }
        case "done": return textArgument(argument).map { .done(summary: $0) }
        default: return nil
        }
    }

    /// Writes `action` the way the prompt teaches it. `parse` reads the result back unchanged.
    public static func format(_ action: Action) -> String {
        switch action {
        case .tap(let element): "tap \(element)"
        case .tapPoint(let x, let y): "tap_xy \(number(x)) \(number(y))"
        case .type(let text): "type \(quote(text))"
        case .enter: "enter"
        case .swipe(let direction): "swipe \(direction.rawValue)"
        case .flick(let direction): "flick \(direction.rawValue)"
        case .doubleTap(let element): "double_tap \(element)"
        case .hold(let element): "hold \(element)"
        case .drag(let fromX, let fromY, let toX, let toY): "drag \(number(fromX)) \(number(fromY)) \(number(toX)) \(number(toY))"
        case .fingers(let paths, let seconds):
            fingers(paths, seconds)
        case .play(let game): format(game)
        case .note(let text): "note \(quote(text))"
        case .control(let control): "button \(quote(control.name)) \(number(control.x)) \(number(control.y))"
        case .grid(let grid):
            "grid \(number(grid.area.left)) \(number(grid.area.top)) \(number(grid.area.right)) \(number(grid.area.bottom)) \(grid.columns) \(grid.rows)"
        case .cell(let column, let row): "cell \(column) \(row)"
        case .moveCell(let fromColumn, let fromRow, let toColumn, let toRow): "move \(fromColumn) \(fromRow) \(toColumn) \(toRow)"
        case .back: "back"
        case .clearText: "clear"
        case .volume(let change, let steps): "volume \(change.rawValue) \(steps)"
        case .show(let panel): "show \(panel.rawValue)"
        case .link(let url): "link \(quote(url))"
        case .ask(let question): "ask \(quote(question))"
        case .repeatEvery(let seconds, let task): "every \(number(seconds)) \(quote(task))"
        case .closeApps: "close_apps"
        case .turnOff: "turn_off"
        case .home: "home"
        case .open(let app): "open \(quote(app))"
        case .wait(let seconds): "wait \(number(seconds))"
        case .confirm(let what): "confirm \(quote(what))"
        case .say(let text): "say \(quote(text))"
        case .done(let summary): summary.isEmpty ? "done" : "done \(quote(summary))"
        }
    }

    // MARK: - Arguments

    private static let elementPattern = #/^[#\[<]?\s*(\d+)\s*[\]>]?(.*)$/#
    private static let pointPattern = #/^\[?\s*(?:x\s*[:=]\s*)?(-?\d+(?:\.\d+)?)\s*(?:,\s*|\s+)(?:y\s*[:=]\s*)?(-?\d+(?:\.\d+)?)\s*[\])]?(.*)$/#
        .ignoresCase()
    private static let secondsPattern = #/^(\d+(?:\.\d+)?)\s*(?:seconds|second|secs|sec|s)?(.*)$/#
        .ignoresCase()

    private static func tap(_ argument: Substring) -> Action? {
        if let point = point(argument) { return .tapPoint(x: point.x, y: point.y) }
        return element(argument).map { .tap(element: $0) }
    }

    private static func element(_ argument: Substring) -> Int? {
        guard let match = argument.wholeMatch(of: elementPattern), isNote(match.2),
              let element = Int(match.1), element >= 1 else { return nil }
        return element
    }

    private static let numberPattern = #/-?\d+(?:\.\d+)?/#

    /// Four numbers, however they are separated: "10 20 30 40", "10,20 -> 30,40".
    private static func drag(_ argument: Substring) -> Action? {
        let numbers = argument.matches(of: numberPattern).compactMap { Double($0.output) }
        guard numbers.count == 4, let first = argument.first, first.isNumber || "-[<".contains(first) else { return nil }
        return .drag(fromX: numbers[0], fromY: numbers[1], toX: numbers[2], toY: numbers[3])
    }

    /// How long a tap within a stick lasts.
    private static let tapTime = 0.12

    /// Four numbers for each finger, then the seconds they stay down, then taps meanwhile.
    private static func fingers(_ argument: Substring, count: Int) -> Action? {
        let numbers = argument.matches(of: numberPattern).compactMap { Double($0.output) }
        let own = count * 4 + 1, extra = numbers.count - own
        guard extra >= 0, extra % 3 == 0, extra <= 9, let first = argument.first, first.isNumber || "-[<".contains(first), numbers[own - 1] > 0,
              extra == 0 || argument.lowercased().contains("tap") else { return nil }
        let seconds = min(max(numbers[own - 1], 0.1), 10)
        let paths = (0..<count).map { FingerPath(fromX: numbers[$0 * 4], fromY: numbers[$0 * 4 + 1], toX: numbers[$0 * 4 + 2], toY: numbers[$0 * 4 + 3]) }
        // "... tap 380 820 1.2": a short touch while the others stay.
        let taps = stride(from: own, to: numbers.count, by: 3).map {
            FingerPath(fromX: numbers[$0], fromY: numbers[$0 + 1], toX: numbers[$0], toY: numbers[$0 + 1],
                       start: min(max(numbers[$0 + 2], 0), max(seconds - tapTime, 0)), seconds: min(tapTime, seconds))
        }
        return .fingers(paths + taps, seconds: seconds)
    }

    /// `play chess white`, `play chess black "<FEN>"`, `play tic_tac_toe 20 300 420 700 "M..T....."`.
    private static func play(_ argument: Substring) -> Action? {
        let name = argument.prefix { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" }
        let game = name.lowercased().filter(\.isLetter)
        let rest = argument.dropFirst(name.count)
        let text = rest.firstIndex(where: isQuote).flatMap { quoted(rest[$0...]) } ?? ""
        let plain = rest.prefix { !isQuote($0) }
        if game == "game" { return rest.contains(where: isQuote) || isNote(rest) ? .play(.other(name: text)) : nil }
        if game == "chess" {
            let words = plain.lowercased().split { !$0.isLetter }
            let asWhite: Bool? = words.contains("white") ? true : words.contains("black") ? false : nil
            return .play(.chess(asWhite: asWhite, position: text))
        }
        let numbers = plain.matches(of: numberPattern).compactMap { Double($0.output) }
        guard numbers.count == 4 else { return nil }
        let area = ScreenArea(left: numbers[0], top: numbers[1], right: numbers[2], bottom: numbers[3])
        switch game {
        case "tictactoe": return .play(.ticTacToe(area, cells: text))
        case "connectfour", "connect": return .play(.connectFour(area, cells: text))
        default: return nil
        }
    }

    private static func fingers(_ paths: [FingerPath], _ seconds: Double) -> String {
        let staying = paths.filter { $0.seconds == nil }, taps = paths.filter { $0.seconds != nil }
        return (staying.count == 1 ? "stick " : "both ")
            + staying.map { "\(number($0.fromX)) \(number($0.fromY)) \(number($0.toX)) \(number($0.toY)) " }.joined()
            + number(seconds) + taps.map { " tap \(number($0.fromX)) \(number($0.fromY)) \(number($0.start))" }.joined()
    }

    /// `button "jump" 380 820`.
    private static func control(_ argument: Substring) -> Action? {
        guard let first = argument.first, isQuote(first), let close = argument.dropFirst().lastIndex(where: isQuote) else { return nil }
        let name = quoted(argument[...close]) ?? "", numbers = argument[argument.index(after: close)...].matches(of: numberPattern).compactMap { Double($0.output) }
        guard !name.isEmpty, numbers.count == 2 else { return nil }
        return .control(GameControl(name: name, x: numbers[0], y: numbers[1]))
    }

    /// `grid 0 230 440 670 8 8`: the edges of a board, its columns and its rows.
    private static func grid(_ argument: Substring) -> Action? {
        let numbers = argument.matches(of: numberPattern).compactMap { Double($0.output) }
        guard numbers.count == 6, let first = argument.first, first.isNumber || "-[<".contains(first),
              (1...40).contains(numbers[4]), (1...40).contains(numbers[5]) else { return nil }
        return .grid(GameGrid(area: ScreenArea(left: numbers[0], top: numbers[1], right: numbers[2], bottom: numbers[3]),
                              columns: Int(numbers[4]), rows: Int(numbers[5])))
    }

    /// Exactly `count` whole numbers from 1 to 40, with nothing but a note after them: "3 4", "3,4 -> 3,5".
    private static func whole(_ argument: Substring, count: Int) -> [Int]? {
        guard let first = argument.first, first.isNumber || "[<".contains(first) else { return nil }
        let matches = argument.matches(of: numberPattern)
        guard matches.count >= count, isNote(argument[matches[count - 1].range.upperBound...].drop { "])>".contains($0) }) else { return nil }
        let numbers = matches.prefix(count).compactMap { Int($0.output) }
        return numbers.count == count && numbers.allSatisfy((1...40).contains) ? numbers : nil
    }

    private static func format(_ game: BoardGame) -> String {
        func board(_ name: String, _ area: ScreenArea, _ cells: String) -> String {
            "play \(name) \(number(area.left)) \(number(area.top)) \(number(area.right)) \(number(area.bottom)) \(quote(cells))"
        }
        switch game {
        case .other(let name): return "play game \(quote(name))"
        case .chess(let asWhite, let position):
            let side = asWhite.map { $0 ? " white" : " black" } ?? ""
            return "play chess\(side)" + (position.isEmpty ? "" : " \(quote(position))")
        case .ticTacToe(let area, let cells): return board("tic_tac_toe", area, cells)
        case .connectFour(let area, let cells): return board("connect_four", area, cells)
        }
    }

    private static func volume(_ argument: Substring) -> Action? {
        let word = argument.prefix { $0.isLetter }
        guard let change = VolumeChange(rawValue: word.lowercased()) else { return nil }
        let rest = argument.dropFirst(word.count).trimmingCharacters(in: .whitespaces)
        if isNote(rest[...]) { return .volume(change, steps: 1) }
        guard let steps = Int(rest.prefix { $0.isNumber }), steps >= 1 else { return nil }
        return .volume(change, steps: min(steps, 16))
    }

    private static func panel(_ argument: Substring) -> Action? {
        let name = argument.lowercased().filter { $0.isLetter }
        return SystemPanel.allCases.first { $0.rawValue.filter(\.isLetter) == name }.map { .show($0) }
    }

    /// `every 10 "scroll to the next video"`, with or without a unit after the number.
    private static func every(_ argument: Substring) -> Action? {
        guard let quote = argument.firstIndex(where: isQuote), let task = quoted(argument[quote...]), !task.isEmpty else { return nil }
        let interval = argument[..<quote].lowercased()
        guard let count = Double(interval.prefix { $0.isNumber || $0 == "." }), count > 0 else { return nil }
        let unit: Double = interval.contains("min") ? 60 : interval.contains("hour") ? 3600 : 1
        return .repeatEvery(seconds: max(1, count * unit), task: task)
    }

    private static func point(_ argument: Substring) -> (x: Double, y: Double)? {
        guard let match = argument.wholeMatch(of: pointPattern), isNote(match.3),
              let x = Double(match.1), let y = Double(match.2) else { return nil }
        return (x, y)
    }

    private static func direction(_ argument: Substring) -> SwipeDirection? {
        let word = argument.drop { isQuote($0) }.prefix { $0.isLetter }
        guard let direction = SwipeDirection(rawValue: word.lowercased()),
              isNote(argument.drop { isQuote($0) }.dropFirst(word.count).drop { isQuote($0) }) else { return nil }
        return direction
    }

    private static func wait(_ argument: Substring) -> Action? {
        if isNote(argument) { return .wait(seconds: 1) }
        guard let match = argument.wholeMatch(of: secondsPattern), isNote(match.2),
              let seconds = Double(match.1) else { return nil }
        return .wait(seconds: seconds)
    }

    /// Quoted text, or the bare argument without trailing punctuation.
    private static func textArgument(_ argument: Substring) -> String? {
        if let first = argument.first, isQuote(first) { return quoted(argument) }
        return String(argument.trimmingTrailing { $0.isWhitespace || ".,;:!".contains($0) })
    }

    /// The text inside a quoted argument, unescaped. The string ends at the last matching
    /// closing quote on the line, so unescaped inner quotes and apostrophes survive; without a
    /// closing quote it runs to the end of the line.
    private static func quoted(_ argument: Substring) -> String? {
        guard let opening = argument.first, isQuote(opening) else { return nil }
        let closers = isDoubleQuote(opening) ? doubleQuotes : singleQuotes
        let body = argument.dropFirst()
        var end = body.endIndex
        var escaped = false
        for index in body.indices {
            if escaped { escaped = false; continue }
            if body[index] == "\\" { escaped = true } else if closers.contains(body[index]) { end = index }
        }
        if end == body.endIndex { end = body.lastIndex { !$0.isWhitespace }.map(body.index(after:)) ?? end }
        return unescape(body[..<end])
    }

    /// Resolves `\"`, `\'` (and typographic quotes), `\\` and `\n`; any other backslash is kept,
    /// so a Windows path or a stray backslash types as written.
    private static func unescape(_ text: Substring) -> String {
        var result = ""
        var escaped = false
        for character in text {
            guard escaped else {
                if character == "\\" { escaped = true } else { result.append(character) }
                continue
            }
            escaped = false
            switch character {
            case "n": result.append("\n")
            case "\\": result.append("\\")
            case _ where isQuote(character): result.append(character)
            default: result += "\\\(character)"
            }
        }
        if escaped { result.append("\\") }
        return result
    }

    // MARK: - Line shape

    private static let doubleQuotes: Set<Character> = ["\"", "\u{201C}", "\u{201D}", "\u{201E}"]
    private static let singleQuotes: Set<Character> = ["'", "\u{2018}", "\u{2019}"]
    private static func isDoubleQuote(_ character: Character) -> Bool { doubleQuotes.contains(character) }
    private static func isQuote(_ character: Character) -> Bool { doubleQuotes.contains(character) || singleQuotes.contains(character) }

    private static let bulletPattern = #/^(?:[-*•‣◦·–—>]+|(?:step\s*)?\(?\d{1,3}\s*[.):]\)?)\s*/#.ignoresCase()

    /// Removes surrounding whitespace, list bullets, numbering and Markdown emphasis.
    private static func stripDecorations(_ line: Substring) -> Substring {
        var text = line.trimmingCharacters(in: .whitespacesAndNewlines)[...]
        while true {
            let before = text.count
            if let bullet = text.prefixMatch(of: bulletPattern) { text = text[bullet.range.upperBound...] }
            text = text.drop { $0 == "`" || $0 == "*" || $0.isWhitespace }
            text = text.trimmingTrailing { $0 == "`" || $0 == "*" || $0.isWhitespace }
            if text.count == before { return text }
        }
    }

    /// Whether the text after a keyword can start an argument: "tap 3", "tap(3)", "say:", "done.".
    private static func startsWithSeparator(_ text: Substring) -> Bool {
        guard let first = text.first else { return true }
        return !(first.isLetter || first.isNumber || first == "_")
    }

    /// Removes one pair of parentheses around the whole argument, as in "tap_xy(376, 870)".
    private static func unwrapParentheses(_ argument: Substring) -> Substring {
        guard argument.first == "(", let close = argument.lastIndex(of: ")") else { return argument }
        return argument[argument.index(after: argument.startIndex)..<close].trimmingCharacters(in: .whitespaces)[...]
    }

    /// Whether what follows an action's arguments is empty or a note like "(the 7 key)" or
    /// "- equals", rather than more words.
    private static func isNote(_ rest: Substring) -> Bool {
        guard let first = rest.first(where: { !$0.isWhitespace }) else { return true }
        return !(first.isLetter || first.isNumber)
    }

    // MARK: - Formatting

    private static func number(_ value: Double) -> String {
        value == value.rounded() && abs(value) < 1e15 ? String(Int(value)) : String(value)
    }

    private static func quote(_ text: String) -> String {
        var escaped = ""
        for character in text {
            switch character {
            case "\\": escaped += "\\\\"
            case "\"": escaped += "\\\""
            case "\n": escaped += "\\n"
            default: escaped.append(character)
            }
        }
        return "\"\(escaped)\""
    }
}

private extension Substring {
    func trimmingTrailing(while predicate: (Character) -> Bool) -> Substring {
        var end = endIndex
        while end > startIndex, predicate(self[index(before: end)]) { end = index(before: end) }
        return self[..<end]
    }
}
