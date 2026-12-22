// Modified for YQcontrol (2026): stopping mid-sentence, carrying on, volume, closing everything, and Arabic.

import Foundation
import StardiveProtocol

/// An utterance the loop acts on itself, at once, without asking the model.
///
/// A command is recognised only when it is the whole utterance after normalising: case and
/// punctuation are ignored, filler words ("please", "okay", "now", "just", "um", "uh") are
/// dropped and an immediately repeated word counts once, so "Stop!", "please stop" and
/// "stop stop stop" all stop. A longer instruction that merely contains a command, such as
/// "stop the timer" or "scroll down and tap Save", goes to the model. "Stop and scroll back up"
/// is a stop followed by a new instruction; see `afterStop`.
///
/// "Go back" is deliberately absent: iOS has no universal back, so the model handles it.
enum LocalCommand: Equatable {
    /// Halt the current task and any countdown.
    case stop
    /// Press Home.
    case home
    /// Reveal content further down the page.
    case scrollDown
    /// Reveal content further up the page.
    case scrollUp
    /// Press a volume button this many times.
    case volume(VolumeChange, steps: Int)
    /// Close every app, this one last.
    case closeApps
    /// The same, asked for as "turn yourself off".
    case turnOff

    init?(utterance: String) {
        let said = Self.normalised(utterance)
        if Self.stops.contains(said) { self = .stop }
        else if Self.homes.contains(said) { self = .home }
        else if Self.scrollsDown.contains(said) { self = .scrollDown }
        else if Self.scrollsUp.contains(said) { self = .scrollUp }
        else if Self.turnsOff.contains(said) { self = .turnOff }
        else {
            let words = said.split(separator: " ").map(String.init)
            if Self.asksToCloseAll(words) { self = .closeApps }
            else if let change = Self.aboutVolume(words) { self = change }
            else { return nil }
        }
    }

    private static let stops: Set<String> = [
        "stop", "stop it", "stop that", "stop this", "stop working", "stop everything", "stop doing that", "stop the task",
        "stop the loop", "stop looping", "stop scrolling", "stop the scrolling", "stop right there", "halt", "enough", "thats enough",
        "cancel", "cancel it", "cancel that", "cancel the task", "never mind", "nevermind", "forget it", "wait", "hold on",
        "no stop", "wait stop",
        "وقف", "توقف", "قف", "اوقف", "وقفي", "توقفي", "خلاص", "بس", "بس خلاص", "خلاص بس", "خلاص وقف", "يكفي", "كفايه", "ستوب",
        "الغي", "الغاء", "الغيها", "كنسل", "وقف الشغل", "وقف المهمه", "وقف التكرار", "وقف اللوب", "استني", "لحظه",
    ]
    private static let homes: Set<String> = [
        "home", "go home", "go to home", "home screen", "go to home screen", "go to the home screen", "go back home",
        "الشاشه الرئيسيه", "روح للشاشه الرئيسيه", "ارجع للشاشه الرئيسيه", "روح للرئيسيه", "ارجع للرئيسيه", "الرئيسيه", "هوم",
    ]
    private static let scrollsDown: Set<String> = [
        "scroll down", "انزل", "انزل تحت", "انزل لتحت", "نزل تحت", "سكرول داون",
    ]
    private static let scrollsUp: Set<String> = [
        "scroll up", "scroll back up", "اطلع فوق", "اطلع لفوق", "ارجع فوق", "ارجع لفوق", "سكرول اب",
    ]
    private static let turnsOff: Set<String> = [
        "turn off", "turn yourself off", "turn off yourself", "turn itself off", "turn off itself", "turn it all off",
        "switch off", "switch yourself off", "shut yourself down", "shut down yourself", "shut yourself off", "close yourself",
        "turn off yqcontrol", "turn off the app", "turn off ictrl", "turn off everything", "turn everything off", "goodbye",
        "اطفي", "طفي", "اطفي نفسك", "طفي نفسك", "سكر نفسك", "اغلق نفسك", "اقفل نفسك", "سكر كل شي", "اطفي كل شي", "طفي كل شي",
        "مع السلامه",
    ]

    // MARK: Closing all apps

    /// "Close all apps", "remove all the background apps", "swipe up and remove all the apps", "سكر كل التطبيقات".
    private static func asksToCloseAll(_ words: [String]) -> Bool {
        guard words.contains(where: closing.contains) else { return false }
        let isAboutAll = words.contains(where: manyApps.contains) || (words.contains(where: oneApp.contains) && words.contains(where: every.contains))
        return isAboutAll && words.allSatisfy {
            closing.contains($0) || manyApps.contains($0) || oneApp.contains($0) || every.contains($0) || around.contains($0)
        }
    }

    private static let closing: Set<String> = [
        "close", "remove", "clear", "kill", "quit", "swipe", "shut", "end", "exit", "clean",
        "سكر", "سكري", "اغلق", "اقفل", "قفل", "شيل", "طفي", "اطفي", "نظف", "سكرلي",
    ]
    private static let manyApps: Set<String> = ["apps", "applications", "التطبيقات", "تطبيقات", "البرامج", "برامج"]
    private static let oneApp: Set<String> = ["app", "تطبيق", "برنامج"]
    private static let every: Set<String> = ["all", "every", "everything", "background", "كل", "جميع", "بالخلفيه", "الخلفيه"]
    private static let around: Set<String> = [
        "the", "of", "my", "in", "from", "up", "away", "out", "off", "down", "that", "are", "and", "them", "phone", "on", "this",
        "running", "open", "opened", "recent", "اللي", "في", "من", "هاي", "هذه", "الموجوده", "بالجوال", "المفتوحه", "الشغاله",
    ]

    // MARK: Volume

    /// "Volume up", "turn the volume down by 5", "louder", "full volume", "ارفع الصوت". Nil for a level
    /// ("volume to 50 percent"), which the model works out.
    private static func aboutVolume(_ words: [String]) -> LocalCommand? {
        guard words.count <= 8, words.contains(where: loudness.contains) else { return nil }
        var steps: Int?
        var wanted: VolumeChange?
        var isFull = false
        for word in words {
            if let number = SpokenNumber.value(word) { steps = Int(number) }
            else if full.contains(word) { isFull = true }
            else if louder.contains(word) || quieter.contains(word) {
                let change: VolumeChange = louder.contains(word) ? .up : .down
                if let wanted, wanted != change { return nil }
                wanted = change
            } else if !loudness.contains(word), !aroundVolume.contains(word) { return nil }
        }
        if isFull { return .volume(wanted ?? .up, steps: 16) }
        guard let change = wanted else { return nil }
        return .volume(change, steps: min(max(steps ?? 2, 1), 16))
    }

    private static let loudness: Set<String> = ["volume", "sound", "louder", "quieter", "الصوت", "صوت", "الصوتي"]
    private static let louder: Set<String> = [
        "up", "raise", "increase", "louder", "higher", "ارفع", "ارفعي", "رفع", "علي", "عل", "زيد", "زود", "اعلي", "كبر",
    ]
    private static let quieter: Set<String> = [
        "down", "lower", "decrease", "reduce", "quieter", "وطي", "وطيه", "خفض", "اخفض", "قلل", "نزل", "اوطي", "خفف", "قصر",
    ]
    private static let full: Set<String> = ["max", "maximum", "full", "all", "الاخر", "للاخر", "ماكس"]
    private static let aroundVolume: Set<String> = [
        "turn", "make", "it", "the", "by", "a", "bit", "little", "more", "times", "time", "steps", "step", "way", "put", "on", "of",
        "شوي", "شويه", "كمان", "اكثر", "مرات", "درجات", "درجه", "الجوال", "التلفون",
    ]

    // MARK: Remarks

    /// Whether an utterance heard during a pause adds nothing to the task: only filler words, or
    /// a request to carry on.
    static func onlyCarriesOn(_ utterance: String) -> Bool {
        carriesOn.contains(normalised(utterance))
    }

    /// Whether a request to carry on means the loop, not whatever was stopped last.
    static func meansTheLoop(_ utterance: String) -> Bool {
        let words = Set(Transcript.words(utterance))
        return !words.isDisjoint(with: ["loop", "looping", "repeating", "scrolling", "اللوب", "لوب", "للوب", "التكرار", "للتكرار", "الحلقه", "للحلقه"])
    }

    private static let carriesOn: Set<String> = [
        "", "continue", "go on", "keep going", "carry on", "resume", "proceed", "yes", "yeah", "continue it", "continue working",
        "keep working", "continue the task", "continue task", "go back to the task", "return to the task", "back to the task",
        "go back to work", "continue the loop", "continue loop", "resume the loop", "resume loop", "return to the loop", "return to loop",
        "go back to the loop", "go back to loop", "back to the loop", "back to loop", "start the loop again", "restart the loop",
        "continue looping", "keep looping", "loop again", "continue scrolling", "keep scrolling", "start scrolling again",
        "كمل", "كملي", "استمر", "تابع", "واصل", "كمل المهمه", "كمل الشغل", "كمل شغلك", "ارجع للمهمه", "ارجع للشغل", "كمل اللوب",
        "كمل التكرار", "ارجع للوب", "ارجع للتكرار", "ارجع للحلقه", "كمل الحلقه", "رجع اللوب", "رجع التكرار", "ايوه", "نعم",
    ]

    /// Whether an utterance puts right what was said before, as "no, Instagram" does.
    static func corrects(_ utterance: String) -> Bool {
        let words = Transcript.words(utterance).drop { ["um", "uh", "oh", "sorry", "اسف"].contains($0) }
        guard let first = words.first else { return false }
        if ["no", "not", "nope", "instead", "wrong", "actually", "لا", "مو", "مش", "قصدي", "اقصد", "غلط", "بدل"].contains(first) { return true }
        return ["i meant", "i mean", "i said", "i want instead"].contains { words.joined(separator: " ").hasPrefix($0) }
    }

    /// Whether an utterance is meant for the loop at all, asked only while a loop runs: a video that
    /// talks is heard too.
    static func isAddressed(_ utterance: String) -> Bool {
        LocalCommand(utterance: utterance) != nil || afterStop(utterance, anywhere: true) != nil
            || SpokenRequest.isRequest(utterance) || (onlyCarriesOn(utterance) && !normalised(utterance).isEmpty)
    }

    // MARK: Stopping

    /// What follows the stop in an utterance that begins by stopping: "scroll back up" in "stop and
    /// scroll back up", nothing in "no, stop". Nil when it doesn't begin so, or when what is to be
    /// stopped is something on the phone, as in "stop the timer".
    ///
    /// With `anywhere`, the last stop in the utterance counts, whatever came before it: while a video
    /// talks, the user's words arrive in one sentence with its own.
    static func afterStop(_ utterance: String, anywhere: Bool = false) -> String? {
        let tokens = utterance.split(whereSeparator: \.isWhitespace).map(String.init)
        let words = tokens.map { Transcript.words($0).joined() }
        let found: Int?
        if anywhere {
            found = words.indices.last { index in
                stopWords.contains(words[index]) && !words[max(0, index - 5)..<index].contains(where: negations.contains)
            }
        } else {
            found = words.indices.first { !words[$0].isEmpty && !beforeStop.contains(words[$0]) }
        }
        guard let stopping = found, stopWords.contains(words[stopping]) else { return nil }
        var index = stopping + 1
        func word(_ index: Int) -> String { index < words.count ? words[index] : "" }
        while index < words.count {
            if words[index].isEmpty || stopWords.contains(words[index]) || afterStopping.contains(words[index]) { index += 1 }
            else if word(index) == "the", ["loop", "task", "scrolling", "looping"].contains(word(index + 1)) { index += 2 }
            else { break }
        }
        guard index < words.count else { return "" }
        var isJoined = false
        while ["and", "then", "also", "و", "ثم", "بعدين", "وبعدين"].contains(word(index)) {
            isJoined = true
            index += 1
        }
        var rest = tokens[min(index, tokens.count)...].joined(separator: " ")
        // The Arabic "and" is written onto the next word.
        if word(index).hasPrefix("و"), SpokenRequest.verbs.contains(String(word(index).dropFirst())) {
            isJoined = true
            rest = String(rest.dropFirst())
        }
        if rest.isEmpty { return "" }
        return isJoined || SpokenRequest.isRequest(rest) || corrects(rest) ? rest : nil
    }

    private static let stopWords: Set<String> = [
        "stop", "stopp", "halt", "cancel", "enough", "وقف", "توقف", "قف", "اوقف", "وقفي", "توقفي", "خلاص", "كنسل", "ستوب", "الغي", "يكفي",
    ]
    private static let negations: Set<String> = ["dont", "not", "never", "wont", "cant", "didnt", "لا", "ما"]
    private static let beforeStop: Set<String> = [
        "no", "hey", "ok", "okay", "wait", "look", "oh", "um", "uh", "please", "just", "now", "listen", "yo", "alright", "well", "so",
        "i", "want", "need", "you", "to", "can", "could", "would", "yq", "yqcontrol",
        "طيب", "يا", "اوكي", "بس", "اسمع",
    ]
    private static let afterStopping: Set<String> = [
        "it", "that", "this", "everything", "working", "doing", "right", "now", "there", "here", "please", "scrolling", "looping",
        "الان", "هلا", "الحين", "المهمه", "الشغل", "اللوب", "التكرار", "لو", "سمحت",
    ]

    // MARK: Words

    private static let filler: Set<String> = [
        "please", "ok", "okay", "now", "just", "um", "uh", "hey", "look", "so", "well", "alright", "oh",
        "طيب", "يلا", "اوكي", "لو", "سمحت", "الان", "هلا", "الحين", "رجاء",
    ]

    /// Lower-case words joined by single spaces, without punctuation, filler or stutters.
    static func normalised(_ utterance: String) -> String {
        var words: [String] = []
        for word in Transcript.words(utterance) where !filler.contains(word) && word != words.last {
            words.append(word)
        }
        return words.joined(separator: " ")
    }
}

/// Telling a request from other talk: the sound of a video, or somebody else.
enum SpokenRequest {
    /// Whether an utterance begins the way requests to the phone do.
    static func isRequest(_ utterance: String) -> Bool {
        let words = Transcript.words(utterance).drop { polite.contains($0) }
        guard let first = words.first else { return false }
        if verbs.contains(first) { return true }
        // "وافتح": the Arabic "and" is written onto the verb.
        return first.hasPrefix("و") && verbs.contains(String(first.dropFirst()))
    }

    private static let polite: Set<String> = [
        "please", "ok", "okay", "now", "just", "um", "uh", "hey", "can", "could", "would", "you", "i", "want", "to", "and", "then", "also",
        "so", "no", "yq", "yqcontrol", "طيب", "يلا", "ممكن", "بدي", "اريد", "ابغي", "ابي", "لو", "سمحت", "هلا", "ثم", "بعدين",
    ]

    static let verbs: Set<String> = [
        "open", "close", "scroll", "swipe", "flick", "go", "tap", "press", "click", "hold", "type", "write", "search", "find", "send",
        "call", "message", "text", "play", "pause", "mute", "unmute", "skip", "next", "previous", "back", "like", "unlike", "follow",
        "save", "share", "comment", "reply", "turn", "switch", "set", "take", "show", "read", "delete", "remove", "clear", "increase",
        "decrease", "raise", "lower", "volume", "louder", "quieter", "continue", "resume", "return", "repeat", "loop", "every", "start",
        "launch", "stop", "cancel", "record", "add", "create", "make", "drag", "move", "copy", "paste", "select", "download", "keep",
        "افتح", "افتحي", "سكر", "اغلق", "اقفل", "اسحب", "انزل", "نزل", "اطلع", "روح", "اذهب", "اضغط", "اكبس", "اكتب", "ابحث", "دور",
        "ارسل", "ابعث", "ابعت", "اتصل", "كلم", "شغل", "وقف", "ارجع", "رجع", "ارفع", "علي", "وطي", "زيد", "قلل", "خفض", "خذ", "صور",
        "احذف", "امسح", "شيل", "كمل", "استمر", "كرر", "كل", "اقرا", "شوف", "حط", "ضيف", "انسخ", "الصق", "اقلب", "قلب", "غير", "مرر",
        "طفي", "اطفي", "التالي", "احفظ", "شارك", "تابع", "سجل", "اختار", "اعمل", "سوي", "نقل",
    ]
}
