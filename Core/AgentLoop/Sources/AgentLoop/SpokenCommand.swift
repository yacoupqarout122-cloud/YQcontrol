// Added for YQcontrol (2026).

import Foundation

/// What the words of an utterance say about it, for the app around the loop.
public enum SpokenCommand {
    /// Whether an utterance steers the task instead of being one: "stop", "keep going", or only filler.
    public static func isRemark(_ utterance: String) -> Bool {
        LocalCommand(utterance: utterance) == .stop || LocalCommand.onlyCarriesOn(utterance)
    }

    /// Seconds of silence after which `transcript` counts as finished, so that a sentence is heard
    /// to its end and people can stop to think in the middle of it. Only "stop" ends at once. A
    /// command that is complete by itself ends a little sooner, and a sentence left hanging ("open
    /// Maps and") gets time to go on. `isComplete` adds commands only the caller knows, and `patience`
    /// is the setting: 1 is normal, more waits longer.
    public static func silence(after transcript: String, patience: Double = 1,
                               isComplete: (String) -> Bool = { _ in false }) -> TimeInterval {
        if LocalCommand(utterance: transcript) == .stop || LocalCommand.afterStop(transcript) == "" { return 0.4 }
        let seconds: TimeInterval
        if LocalCommand(utterance: transcript) != nil || isComplete(transcript) { seconds = 1 }
        else if let last = Transcript.words(transcript).last, hanging.contains(last) { seconds = 2.4 }
        else { seconds = 1.5 }
        return seconds * patience
    }

    /// Words a sentence doesn't end with.
    private static let hanging: Set<String> = [
        "a", "about", "an", "and", "at", "but", "called", "find", "for", "from", "his", "her", "in", "into", "is", "message",
        "my", "named", "of", "on", "or", "saying", "say", "search", "send", "tell", "text", "that", "the", "then", "their",
        "to", "type", "um", "uh", "with", "write", "your", "open", "go", "scroll", "every", "until", "after", "because", "if", "when",
        "و", "ثم", "بعدين", "في", "من", "علي", "الي", "عن", "مع", "افتح", "روح", "اكتب", "ابحث", "ارسل", "ابعث", "كل", "بعد", "اللي",
    ]
}
