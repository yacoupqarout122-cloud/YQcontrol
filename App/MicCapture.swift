// Modified for YQcontrol (2026): clearer voice.

import AVFoundation
import SonioxSpeech

/// Both recognizers share this input path so an audio route change rebuilds either tap.
final class MicCapture {
    static let outputSampleRate: Double = 16_000

    enum Output {
        case native((AVAudioPCMBuffer) -> Void)
        case pcm16(@Sendable (Data) -> Void)
        case meterOnly
    }

    /// The setting "Clear voice". Apple's voice processing removes background noise and the
    /// phone's own sound, and evens out how loud a voice is.
    static let clearVoiceKey = "clearVoice"
    private static var clearsVoice: Bool { UserDefaults.standard.object(forKey: clearVoiceKey) as? Bool ?? true }

    /// How to ask iOS for the microphone.
    enum Request: CaseIterable {
        /// Playing and recording, mixed with other apps' sound. iOS refuses this to an app that is
        /// not in front ("cannot start playing", 561015905).
        case mixed
        /// Recording alone, which an `AudioRecordingIntent` may start behind other apps, and then
        /// `mixed`. Recording alone would silence other apps, and end when one of them plays sound.
        case recordingFirst
    }

    private(set) var engine: AVAudioEngine?
    private var sessionIsActive = false
    private var clearStarts: [ContinuousClock.Instant] = []
    private let lock = NSLock()
    private var buffers = 0
    private var latestLevel: Float = 0

    /// Whether Apple's voice processing is at work now.
    var isClear: Bool { engine?.inputNode.isVoiceProcessingEnabled ?? false }

    /// Monotonic across tap replacements, so the monitor can detect a stalled replacement.
    var stats: (buffers: Int, level: Float) {
        lock.lock(); defer { lock.unlock() }
        return (buffers, latestLevel)
    }

    func start(_ output: Output = .meterOnly, request: Request = .mixed) throws {
        guard engine == nil else { return }
        let session = AVAudioSession.sharedInstance()
        do {
            if request == .recordingFirst {
                try session.setCategory(.record, mode: .default, options: [])
                try session.setActive(true)
                sessionIsActive = true
            }
            // Mixing keeps other apps' audio playing while we listen.
            try session.setCategory(.playAndRecord, mode: .default, options: [.mixWithOthers, .defaultToSpeaker])
            try session.setActive(true)
            sessionIsActive = true
        } catch {
            stop()
            throw error
        }

        if Self.clearsVoice, !restartsTooOften() {
            do {
                try open(output, clearVoice: true)
                clearStarts.append(.now)
                return
            } catch {
                close()
            }
        }
        do {
            try open(output, clearVoice: false)
        } catch {
            stop()
            throw error
        }
    }

    /// Voice processing can change the input's format, which restarts the microphone. Three
    /// starts within ten seconds mean it isn't settling, so the plain microphone is used instead.
    private func restartsTooOften() -> Bool {
        let now = ContinuousClock.now
        clearStarts.removeAll { now - $0 > .seconds(10) }
        return clearStarts.count >= 3
    }

    private func open(_ output: Output, clearVoice: Bool) throws {
        let engine = AVAudioEngine()
        let input = engine.inputNode
        if clearVoice {
            try input.setVoiceProcessingEnabled(true)
            // Other apps' sound stays as loud as it can.
            input.voiceProcessingOtherAudioDuckingConfiguration = .init(enableAdvancedDucking: false, duckingLevel: .min)
        }
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0,
              format.commonFormat == .pcmFormatFloat32, !format.isInterleaved else {
            throw MicError.noInput
        }
        let tap = Tap(output: output, sampleRate: format.sampleRate)
        let size: AVAudioFrameCount = if case .native = output { 1024 } else { 2048 }
        try input.installAudioTap(onBus: 0, bufferSize: size, format: format) { [weak self] buffer, _ in
            guard let self, let level = tap.receive(buffer) else { return }
            self.lock.withLock {
                self.buffers += 1
                self.latestLevel = level
            }
        }
        self.engine = engine
        engine.prepare()
        try engine.start()
    }

    private func close() {
        guard let engine else { return }
        self.engine = nil
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
    }

    /// `keepingSession` is for replacing the engine: behind other apps, iOS might not give the
    /// session back once it has been let go.
    func stop(keepingSession: Bool = false) {
        close()
        guard sessionIsActive, !keepingSession else { return }
        sessionIsActive = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private enum MicError: LocalizedError {
        case noInput
        var errorDescription: String? { "No usable microphone input is available." }
    }

    // One tap owns one converter; only its serial audio callback touches the filter history.
    final class Tap: @unchecked Sendable {
        let output: Output
        var converter: PCM16Converter?

        init(output: Output, sampleRate: Double) {
            self.output = output
            if case .pcm16 = output {
                converter = PCM16Converter(inputSampleRate: sampleRate, outputSampleRate: MicCapture.outputSampleRate)
            }
        }

        func receive(_ buffer: AVReadOnlyAudioPCMBuffer) -> Float? {
            guard buffer.frameLength > 0, case .float(let channel) = buffer.channelData(0) else { return nil }
            return channel.withUnsafeBufferPointer { samples in
                var sum: Float = 0
                for sample in samples { sum += sample * sample }
                switch output {
                case .pcm16(let send):
                    if let data = converter?.convert(samples) { send(data) }
                case .native(let send): send(AVAudioPCMBuffer(copying: buffer))
                case .meterOnly: break
                }
                return min(1, (sum / Float(samples.count)).squareRoot() * 8)
            }
        }
    }
}
