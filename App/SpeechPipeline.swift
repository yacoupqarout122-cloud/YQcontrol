// Modified for YQcontrol (2026): hears sentences to the end, also when Apple's recognizer starts over in
// the middle, expects app names, and knows Arabic.

import ActionModels
import AgentLoop
import AVFoundation
import Speech

/// Turns microphone buffers into utterances using Apple Speech.
///
/// Recognition is restarted after each utterance:
/// an utterance ends when the transcript has not changed for `endpointSilence` seconds,
/// fewer for a command that is clearly complete. When the recognizer itself ends or starts over
/// before that, what it had heard is kept (see `RunningTranscript`) and the utterance goes on.
final class SpeechPipeline {
    enum Failure: Error, CustomStringConvertible {
        case microphoneDenied, speechDenied, recognizerUnavailable

        var description: String {
            switch self {
            case .microphoneDenied: "Microphone access was denied."
            case .speechDenied: "Speech recognition access was denied."
            case .recognizerUnavailable: "Speech recognition is not available for this language."
            }
        }
    }

    /// Called on the main queue with the transcript so far of the utterance in progress.
    var onPartial: ((String) -> Void)?
    /// Called on the main queue once per finished utterance.
    var onUtterance: ((String) -> Void)?

    /// Seconds without a transcript change that end the utterance `transcript`.
    var endpointSilence: (_ transcript: String) -> TimeInterval = { transcript in
        SpokenCommand.silence(after: transcript, patience: Patience.current.factor, isComplete: { InstantActionModel.app(named: $0) != nil })
    }

    /// Words this app hears often, which the recognizer would otherwise take for others.
    private static let expected = [
        "YQcontrol", "WhatsApp", "TikTok", "Snapchat", "Instagram", "YouTube", "Telegram", "Safari", "Settings",
        "open", "go home", "go back", "scroll down", "scroll up", "swipe left", "swipe right", "tap", "search for",
        "type", "send", "stop", "cancel", "never mind", "keep going", "every ten seconds", "return to the loop", "volume up",
        "close all apps",
    ]
    private static let expectedInArabic = [
        "واتساب", "تيك توك", "سناب شات", "انستغرام", "يوتيوب", "تلغرام", "الإعدادات", "الكاميرا", "افتح", "انزل", "اطلع فوق",
        "ارجع", "اضغط", "ابحث عن", "اكتب", "ارسل", "وقف", "كمل", "كل عشر ثواني", "ارجع للوب", "ارفع الصوت", "وطي الصوت", "سكر كل التطبيقات",
    ]

    /// Whether iOS has yet to ask the user about speech recognition, which it does only in the app.
    static var isUndecided: Bool { SFSpeechRecognizer.authorizationStatus() == .notDetermined }

    private let locale: Locale
    private let recognizer: SFSpeechRecognizer?
    private let lock = NSLock()
    private var request: SFSpeechAudioBufferRecognitionRequest?

    // Main queue only.
    private var task: SFSpeechRecognitionTask?
    private var transcript = RunningTranscript()
    private var changedAt = Date.distantPast
    private var current: String { transcript.text }
    private var endpoint: DispatchWorkItem?
    private var running = false
    private(set) var onDevice = false
    private(set) var restarts = 0
    private(set) var lastError = ""

    init(locale: Locale = Locale(identifier: "en-US")) {
        self.locale = locale
        recognizer = SFSpeechRecognizer(locale: locale)
    }

    static func requestPermissions() async throws {
        guard await AVAudioApplication.requestRecordPermission() else { throw Failure.microphoneDenied }
        let status = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
        }
        guard status == .authorized else { throw Failure.speechDenied }
    }

    func start() throws {
        guard !running else { return }
        guard let recognizer, recognizer.isAvailable else { throw Failure.recognizerUnavailable }

        running = true
        beginRecognition()
    }

    func stop() {
        guard running else { return }
        running = false
        endpoint?.cancel()
        endpoint = nil
        endRecognition()
        transcript = RunningTranscript()
    }

    // MARK: - Audio thread

    func append(_ buffer: AVAudioPCMBuffer) {
        lock.withLock { request?.append(buffer) }
    }

    // MARK: - Recognition (main queue)

    private func beginRecognition() {
        guard running, let recognizer else { return }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.taskHint = .dictation
        request.contextualStrings = locale.language.languageCode?.identifier == "ar" ? Self.expectedInArabic + Self.expected : Self.expected
        onDevice = recognizer.supportsOnDeviceRecognition
        request.requiresOnDeviceRecognition = onDevice

        lock.lock()
        self.request = request
        lock.unlock()

        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            DispatchQueue.main.async {
                self?.handle(result: result, error: error, for: request)
            }
        }
    }

    private func endRecognition() {
        lock.lock()
        let old = request
        request = nil
        lock.unlock()
        old?.endAudio()
        task?.cancel()
        task = nil
    }

    private func handle(result: SFSpeechRecognitionResult?, error: Error?, for request: SFSpeechAudioBufferRecognitionRequest) {
        lock.lock()
        let isCurrent = request === self.request
        lock.unlock()
        guard running, isCurrent else { return }

        if let result {
            let before = current
            transcript.hear(result.bestTranscription.formattedString, after: Date.now.timeIntervalSince(changedAt))
            if current != before {
                changedAt = .now
                onPartial?(current)
                scheduleEndpoint()
            }
            if result.isFinal {
                goOnListening()
                return
            }
        }
        if let error {
            // Long silences end a task with an error; start a fresh one.
            lastError = (error as NSError).localizedDescription
            goOnListening(after: 0.3)
        }
    }

    /// Replaces a recognizer that has ended. The utterance in progress goes on: only silence ends it.
    private func goOnListening(after delay: TimeInterval = 0) {
        transcript.recognizerEnded()
        endRecognition()
        restarts += 1
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, self.running, self.task == nil else { return }
            self.beginRecognition()
        }
    }

    private func scheduleEndpoint() {
        endpoint?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.finishUtterance() }
        endpoint = item
        DispatchQueue.main.asyncAfter(deadline: .now() + endpointSilence(current), execute: item)
    }

    private func finishUtterance() {
        endpoint?.cancel()
        endpoint = nil
        let text = current.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty { onUtterance?(text) }
        goOnListening()
        transcript = RunningTranscript()
    }
}
