// Modified for YQcontrol (2026): hears quieter speech, waits for the end of the sentence, and copes with noise.

import Foundation

/// Endpoints that accept files need one WAV per command, not a request per mic buffer.
/// At 16 kHz each 20 ms frame contains 320 little-endian mono samples.
struct CommandAudio {
    private static let frameSize = 640
    private var pending = Data()
    private var samples = Data()
    private var voicedFrames = 0
    private var quietFrames = 0
    private var noiseFloor = 60.0
    /// Frames of quiet that end a command: long enough to think between words without the command
    /// being cut in two.
    private let endingQuiet: Int
    /// Set while a video plays that the microphone may hear: clips then end sooner, and a long one is
    /// cut and used, because a "stop" may be in it.
    var isOverVideo = false
    private static let quietOverVideo = 35
    private static let longestOverVideo = 8 * 32_000
    /// A minute without any pause is noise, not a command.
    private static let longest = 60 * 32_000

    /// `silence`: seconds of quiet that end a command.
    init(silence: Double = 1.4) {
        endingQuiet = max(10, Int((silence * 50).rounded()))
    }

    /// Whether a command is being spoken right now. A click or a cough is shorter than this.
    var isSpeaking: Bool { voicedFrames >= 5 }

    mutating func append(_ chunk: Data) -> [Data] {
        var clips: [Data] = []
        pending.append(chunk)
        while pending.count >= Self.frameSize {
            let frame = pending.prefix(Self.frameSize)
            let energy = frame.withUnsafeBytes { bytes -> Double in
                var total = 0.0
                for i in stride(from: 0, to: bytes.count, by: 2) {
                    let value = Double(bytes.loadUnaligned(fromByteOffset: i, as: Int16.self))
                    total += value * value
                }
                return (total / 320).squareRoot()
            }
            samples.append(frame)
            pending.removeFirst(Self.frameSize)
            if energy > max(110, noiseFloor * 2.5) {
                voicedFrames += 1
                quietFrames = 0
            } else if voicedFrames == 0 {
                noiseFloor += (energy - noiseFloor) * 0.05
                // Keep 200 ms of leading audio for soft consonants.
                samples = samples.suffix(Self.frameSize * 10)
            } else {
                quietFrames += 1
                if quietFrames >= (isOverVideo ? min(Self.quietOverVideo, endingQuiet) : endingQuiet) {
                    if voicedFrames >= 5 { clips.append(wav()) }
                    startOver()
                }
            }
            if isOverVideo, samples.count > Self.longestOverVideo {
                clips.append(wav())
                startOver()
            } else if samples.count > Self.longest {
                // From now on this is what quiet sounds like here.
                noiseFloor = energy
                startOver()
            }
        }
        return clips
    }

    private mutating func startOver() {
        samples = Data()
        voicedFrames = 0
        quietFrames = 0
    }

    private func wav() -> Data {
        var data = Data("RIFF".utf8)
        func write<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        write(UInt32(36 + samples.count))
        data.append(contentsOf: "WAVEfmt ".utf8)
        write(UInt32(16))
        write(UInt16(1))
        write(UInt16(1))
        write(UInt32(16_000))
        write(UInt32(32_000))
        write(UInt16(2))
        write(UInt16(16))
        data.append(contentsOf: "data".utf8)
        write(UInt32(samples.count))
        data.append(samples)
        return data
    }
}
