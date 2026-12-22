// Added for YQcontrol (2026).

import Foundation

/// What the words of an utterance say about it, for the app around the loop.
public enum SpokenCommand {
    /// Whether an utterance steers the task instead of being one: "stop", "keep going", or only filler.
    public static func isRemark(_ utterance: String) -> Bool {
        LocalCommand(utterance: utterance) == .stop || LocalCommand.onlyCarriesOn(utterance)
    }

    /// Seconds of silence after which `transcript` counts as finished. A command that is complete
    /// by itself ends soon, and a sentence left hanging ("open Maps and") gets time to go on.
    /// `isComplete` adds commands only the caller knows.
    public static func silence(after transcript: String, isComplete: (String) -> Bool = { _ in false }) -> TimeInterval {
        if LocalCommand(utterance: transcript) != nil || isComplete(transcript) { return 0.45 }
        guard let last = Transcript.words(transcript).last else { return 0.9 }
        return hanging.contains(last) ? 1.5 : 0.9
    }

    /// Words a sentence doesn't end with.
    private static let hanging: Set<String> = [
        "a", "about", "an", "and", "at", "but", "called", "find", "for", "from", "his", "her", "in", "into", "is", "message",
        "my", "named", "of", "on", "or", "saying", "say", "search", "send", "tell", "text", "that", "the", "then", "their",
        "to", "type", "um", "uh", "with", "write", "your",
    ]
}
