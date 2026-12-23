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
/// closed meanwhile, so that it doesn't hear itself. The volume buttons turn the voice up and down
/// while it speaks.
@MainActor
final class Speaker: NSObject, AVSpeechSynthesizerDelegate, AVAudioPlayerDelegate {
    /// The setting "Speak answers".
    static let key = "speaksAnswers"
    private static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }

    let gate = MicGate()
    /// Whether iOS turns the voice down by itself, as it does for ordinary sound.
    var systemTurnsVoice: () -> Bool = { false }
    private let synthesizer = AVSpeechSynthesizer()
    private let buttons = VolumeButtons()
    private var player: AVAudioPlayer?
    /// Whether the synthesizer speaks directly, because its speech couldn't be collected.
    private var speaksDirectly = false
    private var spoken = 0
    private var opening: Task<Void, Never>?

    override init() {
        super.init()
        synthesizer.delegate = self
        buttons.onPress = { [weak self] change in self?.turn(change) }
    }

    /// Follows the volume buttons from now on, until `stop`.
    func begin() { buttons.start() }

    func say(_ text: String) {
        guard Self.isOn, !text.isEmpty else { return }
        silence()
        spoken += 1
        let count = spoken
        let text = Self.shortened(text)
        gate.close()
        // Should the voice never report its end, the microphone still opens again.
        openGate(after: 5 + Double(text.count) * 0.12)
        let speech = RenderedSpeech()
        synthesizer.write(Self.utterance(text)) { @Sendable [weak self] buffer in
            guard speech.take(buffer) else { return }
            Task { @MainActor in self?.play(speech, text: text, count: count) }
        }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.6))
            guard let self, self.spoken == count, self.player == nil, !self.speaksDirectly else { return }
            self.speakDirectly(text)
        }
    }

    func stop() {
        spoken += 1
        silence()
        buttons.stop()
        opening?.cancel()
        gate.open()
    }

    private func silence() {
        synthesizer.stopSpeaking(at: .immediate)
        player?.stop()
        player = nil
        speaksDirectly = false
    }

    private func play(_ speech: RenderedSpeech, text: String, count: Int) {
        guard spoken == count, player == nil, !speaksDirectly else { return }
        guard let sound = speech.wav, let player = try? AVAudioPlayer(data: sound, fileTypeHint: AVFileType.wav.rawValue) else {
            return speakDirectly(text)
        }
        player.delegate = self
        player.volume = VoiceVolume.gain
        guard player.play() else { return speakDirectly(text) }
        self.player = player
        openGate(after: player.duration + 1.5)
    }

    private func speakDirectly(_ text: String) {
        synthesizer.stopSpeaking(at: .immediate)
        speaksDirectly = true
        let words = Self.utterance(text)
        words.volume = VoiceVolume.gain
        synthesizer.speak(words)
        openGate(after: 3 + Double(text.count) * 0.12)
    }

    private func turn(_ change: VolumeChange) {
        guard let player, player.isPlaying, !systemTurnsVoice() else { return }
        VoiceVolume.turn(change)
        player.setVolume(VoiceVolume.gain, fadeDuration: 0.08)
    }

    private static func utterance(_ text: String) -> AVSpeechUtterance {
        let words = AVSpeechUtterance(string: text)
        words.voice = SpokenText.isArabic(text)
            ? AVSpeechSynthesisVoice(language: "ar-001") ?? AVSpeechSynthesisVoice(language: "ar-SA")
            : AVSpeechSynthesisVoice(language: "en-US")
        return words
    }

    /// Long answers are on the screen; the voice reads their beginning.
    private static func shortened(_ text: String) -> String {
        guard text.count > 260 else { return text }
        let start = text.prefix(260)
        let end = start.lastIndex { ".!?؟\n".contains($0) } ?? start.lastIndex(of: " ") ?? start.endIndex
        return String(start[..<end])
    }

    /// Opens the microphone later, instead of at the time set before.
    private func openGate(after seconds: Double) {
        opening?.cancel()
        opening = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            self?.gate.open()
        }
    }

    // The last word is still in the room for a moment.
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        // Collecting the speech ends here too, before any of it was played.
        Task { @MainActor in if self.speaksDirectly { self.openGate(after: 0.3) } }
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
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
