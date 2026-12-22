// Modified for YQcontrol (2026): Arabic, and transcripts that start over.

import Foundation
import StardiveProtocol

/// Comparisons between transcripts of the same sentence at different moments. Case and
/// punctuation are ignored, since a recogniser revises both as it hears more.
enum Transcript {
    /// The words of `text` in lower case, without punctuation, with the spellings of Arabic made one.
    static func words(_ text: String) -> [String] { SpokenText.words(text) }

    static func sameWords(_ one: String, _ other: String) -> Bool {
        words(one) == words(other)
    }

    /// Whether `later` says everything `earlier` did and possibly more. The last word of
    /// `earlier` may have been cut off: "open Google Trans" is extended by "open Google Translate".
    static func extends(_ later: String, _ earlier: String) -> Bool {
        let earlier = words(earlier), later = words(later)
        guard let cutOff = earlier.last else { return true }
        guard later.count >= earlier.count, later[earlier.count - 1].hasPrefix(cutOff) else { return false }
        return Array(later.prefix(earlier.count - 1)) == Array(earlier.dropLast())
    }

    /// Whether the last word of `transcript`, which may be cut off or about to be followed by
    /// more of a name, could be part of `name`: "open Google" ends inside "Google Translate",
    /// and "open the calc" inside "Calculator".
    static func endsInside(_ transcript: String, name: String) -> Bool {
        guard let last = words(transcript).last else { return false }
        return words(name).contains { $0.hasPrefix(last) || last.hasPrefix($0) }
    }
}

/// Puts together the transcript of one utterance from a recognizer that starts over after a pause.
///
/// Since iOS 18 Apple's recognizer can drop everything it had heard when the speaker pauses for a
/// second or two: "open Instagram and go to", then only "the story". What it drops is kept here.
public struct RunningTranscript: Sendable {
    /// Everything heard so far.
    public var text: String { [kept, latest].filter { !$0.isEmpty }.joined(separator: " ") }
    private var kept = ""
    private var latest = ""

    public init() {}

    /// Takes in what the recognizer reports now, `silence` seconds after its last report.
    public mutating func hear(_ report: String, after silence: TimeInterval = 0) {
        let old = Transcript.words(latest), new = Transcript.words(report)
        guard !new.isEmpty else {
            // An empty report clears its own words, not those that were heard.
            if !old.isEmpty { startOver() }
            return
        }
        if !kept.isEmpty, new.starts(with: Transcript.words(kept)) {
            // The whole sentence is back.
            kept = ""
        } else if startsOver(old, new, after: silence) {
            startOver()
        }
        latest = report
    }

    /// The recognizer was replaced: its next report begins with nothing heard so far.
    public mutating func recognizerEnded() { startOver() }

    private mutating func startOver() {
        kept = text
        latest = ""
    }

    /// A revision keeps most of the words. A report that is shorter and shares neither its first
    /// word nor most of its words with the last one is about something said later. After a silence
    /// long enough to have been dropped, it need not be shorter.
    private func startsOver(_ old: [String], _ new: [String], after silence: TimeInterval) -> Bool {
        guard let last = old.first, let first = new.first, !last.hasPrefix(first), !first.hasPrefix(last) else { return false }
        guard silence >= 0.8 || (old.count >= 2 && new.count < old.count) else { return false }
        let shared = new.filter(old.contains).count
        return shared * 2 <= new.count
    }
}
