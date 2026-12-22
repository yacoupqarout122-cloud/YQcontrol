// Added for YQcontrol (2026).

import AVFoundation
import Foundation
import StardiveProtocol

/// The languages the user speaks to YQcontrol.
enum SpokenLanguage: String, CaseIterable {
    case both, english, arabic

    static let key = "spokenLanguage"

    /// What the user chose; nil until they have.
    static var chosen: SpokenLanguage? { UserDefaults.standard.string(forKey: key).flatMap(SpokenLanguage.init) }
    /// English alone until the user has chosen, as before there was a choice.
    static var current: SpokenLanguage { chosen ?? .english }

    var title: String {
        switch self {
        case .both: "English + العربية"
        case .english: "English"
        case .arabic: "العربية"
        }
    }

    /// The codes a recognizer that knows many languages is told to expect.
    var codes: [String] {
        switch self {
        case .both: ["en", "ar"]
        case .english: ["en"]
        case .arabic: ["ar"]
        }
    }

    /// Apple's recognizer hears one language at a time, English when both were asked for.
    var appleLocale: Locale { Locale(identifier: self == .arabic ? "ar-SA" : "en-US") }
}

/// How long YQcontrol waits in silence before it takes a sentence as finished.
enum Patience: String, CaseIterable {
    case quick, normal, patient

    static let key = "patience"
    static var current: Patience { UserDefaults.standard.string(forKey: key).flatMap(Patience.init) ?? .normal }

    var title: String {
        switch self {
        case .quick: "Quick"
        case .normal: "Normal"
        case .patient: "Patient"
        }
    }

    var factor: Double {
        switch self {
        case .quick: 0.65
        case .normal: 1
        case .patient: 1.6
        }
    }
}

/// Reads out what YQcontrol asks and answers, with an Arabic voice for Arabic. The microphone is
/// closed meanwhile, so that it doesn't hear itself.
@MainActor
final class Speaker: NSObject, AVSpeechSynthesizerDelegate {
    /// The setting "Speak answers".
    static let key = "speaksAnswers"
    private static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }

    let gate = MicGate()
    private let synthesizer = AVSpeechSynthesizer()
    private var spoken = 0

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    func say(_ text: String) {
        guard Self.isOn, !text.isEmpty else { return }
        let words = AVSpeechUtterance(string: Self.shortened(text))
        words.voice = SpokenText.isArabic(text)
            ? AVSpeechSynthesisVoice(language: "ar-001") ?? AVSpeechSynthesisVoice(language: "ar-SA")
            : AVSpeechSynthesisVoice(language: "en-US")
        spoken += 1
        gate.close()
        synthesizer.speak(words)
        // Should the voice never report its end, the microphone still opens again.
        openGate(after: 3 + Double(words.speechString.count) * 0.12)
    }

    func stop() {
        synthesizer.stopSpeaking(at: .immediate)
        spoken += 1
        gate.open()
    }

    /// Long answers are on the screen; the voice reads their beginning.
    private static func shortened(_ text: String) -> String {
        guard text.count > 260 else { return text }
        let start = text.prefix(260)
        let end = start.lastIndex { ".!?؟\n".contains($0) } ?? start.lastIndex(of: " ") ?? start.endIndex
        return String(start[..<end])
    }

    private func openGate(after seconds: Double) {
        let count = spoken
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard let self, self.spoken == count else { return }
            self.gate.open()
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        // The last word is still in the room for a moment.
        Task { @MainActor in self.openGate(after: 0.3) }
    }
}

/// Whether sound from the microphone reaches the recognizer. Read on the audio thread.
final class MicGate: @unchecked Sendable {
    private let lock = NSLock()
    private var isClosed = false

    var isOpen: Bool { lock.withLock { !isClosed } }
    func open() { lock.withLock { isClosed = false } }
    func close() { lock.withLock { isClosed = true } }
}
