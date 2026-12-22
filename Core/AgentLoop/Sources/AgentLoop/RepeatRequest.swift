// Added for YQcontrol (2026).

import Foundation
import StardiveProtocol

/// "Every 10 seconds scroll to another video", "like the post every minute", "كل 10 ثواني اسحب للفيديو التالي".
///
/// Only a sentence that is nothing but a task and how often to do it is read here. One that has
/// something else to do first, as "open TikTok and every 10 seconds …", goes to the model, which
/// does that and then starts the same loop.
struct RepeatRequest: Equatable {
    let seconds: TimeInterval
    let task: String

    init(seconds: TimeInterval, task: String) {
        self.seconds = min(max(seconds, 1), 86_400)
        self.task = task
    }

    /// The request in `utterance`, or nil when it isn't one.
    static func read(_ utterance: String) -> RepeatRequest? {
        let tokens = utterance.split(whereSeparator: \.isWhitespace).map(String.init)
        let words = tokens.map { Transcript.words($0).joined() }
        for index in words.indices where ["every", "each", "كل"].contains(words[index]) {
            guard let often = interval(words, at: index + 1) else { continue }
            let before = trimmed(words, 0..<index), after = trimmed(words, often.next..<words.count)
            // One side is the task; both would be two things to do.
            guard before.isEmpty != after.isEmpty else { return nil }
            let range = before.isEmpty ? after : before
            if !before.isEmpty, words[range].contains(where: joins) { return nil }
            let task = tokens[range].joined(separator: " ").trimmingCharacters(in: .punctuationCharacters.union(.whitespaces))
            guard !task.isEmpty else { return nil }
            return RepeatRequest(seconds: often.seconds, task: task)
        }
        return nil
    }

    /// The gesture that does the whole task, when a single one does: going to another video, or scrolling.
    var move: Action? { Self.move(for: task) }

    static func move(for task: String) -> Action? {
        let words = Transcript.words(task)
        guard !words.isEmpty, words.allSatisfy({ moving.contains($0) || onward.contains($0) || backward.contains($0) || things.contains($0) || around.contains($0) || sideways[$0] != nil }),
              words.contains(where: { moving.contains($0) || onward.contains($0) || backward.contains($0) }) else { return nil }
        let goesBack = words.contains(where: backward.contains)
        let isSwipe = words.contains { ["swipe", "flick", "اسحب"].contains($0) }
        if isSwipe, let direction = words.compactMap({ sideways[$0] }).first { return .flick(direction) }
        guard words.allSatisfy({ sideways[$0] == nil }) else { return nil }
        // Content scrolls up when the finger goes down; "swipe up" is about the finger.
        let saysUp = words.contains { ["up", "فوق", "لفوق"].contains($0) }, saysDown = words.contains { ["down", "تحت", "لتحت"].contains($0) }
        let direction: SwipeDirection = if isSwipe, !goesBack { saysDown ? .down : .up } else { goesBack || saysUp ? .down : .up }
        let isAboutVideos = isSwipe || words.contains { things.contains($0) || onward.contains($0) }
        return isAboutVideos ? .flick(direction) : .swipe(direction)
    }

    private static let moving: Set<String> = [
        "scroll", "scrolling", "swipe", "flick", "go", "move", "skip", "change", "switch", "keep",
        "اسحب", "اقلب", "قلب", "غير", "انتقل", "روح", "انزل", "نزل", "اطلع", "مرر", "سكرول",
    ]
    private static let onward: Set<String> = [
        "next", "another", "new", "different", "other", "following", "التالي", "للتالي", "الثاني", "ثاني", "تاني", "بعده", "جديد", "غيره",
    ]
    private static let backward: Set<String> = ["back", "previous", "last", "السابق", "للسابق", "قبله", "ارجع"]
    private static let things: Set<String> = [
        "video", "videos", "reel", "reels", "short", "shorts", "clip", "clips", "post", "posts", "tiktok", "tiktoks", "one",
        "فيديو", "الفيديو", "للفيديو", "لفيديو", "فيديوهات", "الفيديوهات", "مقطع", "المقطع", "للمقطع", "لمقطع", "ريل", "ريلز", "الريل",
    ]
    private static let around: Set<String> = [
        "to", "the", "a", "an", "on", "my", "me", "it", "of", "up", "down", "again", "please", "for",
        "اللي", "الي", "علي", "تحت", "لتحت", "فوق", "لفوق", "واحد", "مره", "اخري",
    ]
    private static let sideways: [String: SwipeDirection] = ["left": .left, "right": .right, "يسار": .left, "يمين": .right]

    // MARK: How often

    /// The interval whose words start at `index`, and the index after them.
    private static func interval(_ words: [String], at index: Int) -> (seconds: TimeInterval, next: Int)? {
        guard index < words.count else { return nil }
        let first = words[index]
        if let seconds = fixed[first] ?? units[first] { return (seconds, index + 1) }
        // "10s", "10-second"
        let digits = first.prefix { $0.isNumber }
        if !digits.isEmpty, let count = Double(digits), let length = units[String(first.dropFirst(digits.count))] {
            return (count * length, index + 1)
        }
        for amount in amounts where Array(words[index...].prefix(amount.words.count)) == amount.words {
            let next = index + amount.words.count
            if next < words.count, let length = units[words[next]] { return (amount.count * length, next + 1) }
        }
        guard let number = SpokenNumber.read(words, at: index), number.next < words.count,
              let length = units[words[number.next]] else { return nil }
        return (number.value * length, number.next + 1)
    }

    private static let amounts: [(words: [String], count: Double)] = [
        (["couple", "of"], 2), (["a", "couple", "of"], 2), (["few"], 5), (["a", "few"], 5), (["half", "a"], 0.5), (["half"], 0.5),
        (["a"], 1), (["نص"], 0.5), (["نصف"], 0.5), (["كم"], 5),
    ]

    private static let units: [String: TimeInterval] = [
        "second": 1, "seconds": 1, "sec": 1, "secs": 1, "s": 1, "minute": 60, "minutes": 60, "min": 60, "mins": 60, "hour": 3600, "hours": 3600,
        "ثانيه": 1, "ثواني": 1, "ثوان": 1, "دقيقه": 60, "دقائق": 60, "دقايق": 60, "ساعه": 3600, "ساعات": 3600,
    ]
    private static let fixed: [String: TimeInterval] = ["ثانيتين": 2, "دقيقتين": 120, "ساعتين": 7200]

    // MARK: The rest of the sentence

    /// `range` without the words around a task: politeness at its start, "in a loop" and "until I say stop" at its end.
    private static func trimmed(_ words: [String], _ range: Range<Int>) -> Range<Int> {
        var range = range
        while let first = range.first, words[first].isEmpty || opening.contains(words[first]) { range.removeFirst() }
        var changed = true
        while changed {
            changed = false
            while let last = range.last, words[last].isEmpty || closing.contains(words[last]) {
                range.removeLast()
                changed = true
            }
            for phrase in endings where range.count >= phrase.count && Array(words[range].suffix(phrase.count)) == phrase {
                range.removeLast(phrase.count)
                changed = true
            }
        }
        return range
    }

    private static func joins(_ word: String) -> Bool {
        ["and", "then", "after", "ثم", "بعدين", "وبعدين"].contains(word)
            || (word.hasPrefix("و") && SpokenRequest.verbs.contains(String(word.dropFirst())))
    }

    private static let opening: Set<String> = [
        "please", "ok", "okay", "now", "um", "uh", "hey", "can", "could", "you", "i", "want", "to", "so", "and", "then", "just",
        "طيب", "يلا", "ممكن", "بدي", "اريد", "ابغي", "ابي",
    ]
    private static let closing: Set<String> = ["please", "endlessly", "forever", "nonstop", "and", "then", "دائما", "للابد"]
    private static let endings: [[String]] = [
        ["in", "a", "loop"], ["on", "a", "loop"], ["on", "loop"], ["in", "loop"], ["in", "an", "endless", "loop"], ["non", "stop"],
        ["until", "i", "say", "stop"], ["till", "i", "say", "stop"], ["until", "i", "stop"], ["till", "i", "stop"],
        ["until", "i", "stop", "you"], ["till", "i", "stop", "you"], ["until", "i", "stop", "it"], ["till", "i", "stop", "it"],
        ["until", "i", "tell", "you", "to", "stop"], ["till", "i", "tell", "you", "to", "stop"], ["without", "stopping"],
        ["and", "its", "endless"], ["its", "endless"], ["endless"], ["over", "and", "over"], ["again", "and", "again"], ["all", "the", "time"],
        ["بدون", "توقف"], ["بشكل", "مستمر"], ["لحد", "ما", "اقول", "وقف"], ["لين", "اقول", "وقف"], ["حتي", "اقول", "وقف"], ["حتي", "اوقفك"],
    ]
}
