// Added for YQcontrol (2026).

import AVFoundation
import MediaPlayer
import StardiveProtocol

/// How loud YQcontrol speaks, apart from the iPhone's own volume. While "Clear voice" is on, iOS
/// handles the app's sound like a call, and the volume buttons may not reach it.
enum VoiceVolume {
    static let key = "voiceVolume"
    static let range = 0.1...1.0

    static var level: Double {
        get { min(max(UserDefaults.standard.object(forKey: key) as? Double ?? 1, range.lowerBound), range.upperBound) }
        set { UserDefaults.standard.set(min(max(newValue, range.lowerBound), range.upperBound), forKey: key) }
    }

    /// The ear hears half the power as only a little quieter, so the steps grow towards the quiet end.
    static var gain: Float { Float(pow(level, 1.8)) }

    /// One press of a volume button.
    static func turn(_ change: VolumeChange) { level += change == .up ? 0.12 : -0.12 }
}

/// Makes presses of the volume buttons out of the volumes that iOS reports. The same press can be
/// reported in several ways, and counts once.
struct VolumePresses {
    enum Source { case session, slider, notice }

    private var last: [Source: Float] = [:]
    private var press: (source: Source, change: VolumeChange, at: Date)?

    mutating func heard(_ volume: Float, from source: Source, at now: Date = .now) -> VolumeChange? {
        let before = last.updateValue(volume, forKey: source)
        let change: VolumeChange
        if let before, abs(volume - before) > 0.004 { change = volume < before ? .down : .up }
        // At either end the volume stays the same, but a notice still comes with each press.
        else if source == .notice, volume <= 0.001 { change = .down }
        else if source == .notice, volume >= 0.999 { change = .up }
        else { return nil }
        if let press, press.source != source, press.change == change, now.timeIntervalSince(press.at) < 0.3 { return nil }
        press = (source, change, now)
        return change
    }
}

/// Watches the volume buttons in every way iOS offers, because none of them is reliable behind other apps.
@MainActor
final class VolumeButtons {
    var onPress: ((VolumeChange) -> Void)?
    private var presses = VolumePresses()
    private var observation: NSKeyValueObservation?
    private var tokens: [NSObjectProtocol] = []
    private var polling: Task<Void, Never>?
    private lazy var systemSlider = MPVolumeView(frame: CGRect(x: -200, y: -200, width: 100, height: 30))

    func start() {
        guard observation == nil else { return }
        presses = VolumePresses()
        observation = AVAudioSession.sharedInstance().observe(\.outputVolume, options: [.initial, .new]) { [weak self] _, change in
            guard let volume = change.newValue else { return }
            Task { @MainActor in self?.heard(volume, .session) }
        }
        let center = NotificationCenter.default
        for name in ["SystemVolumeDidChange", "AVSystemController_SystemVolumeDidChangeNotification"] {
            tokens.append(center.addObserver(forName: .init(name), object: nil, queue: .main) { [weak self] notice in
                let info = notice.userInfo ?? [:]
                let reason = info["Reason"] ?? info["AVSystemController_AudioVolumeChangeReasonNotificationParameter"]
                guard reason as? String ?? "ExplicitVolumeChange" == "ExplicitVolumeChange",
                      let volume = (info["Volume"] ?? info["AVSystemController_AudioVolumeNotificationParameter"]) as? NSNumber else { return }
                let value = volume.floatValue
                Task { @MainActor in self?.heard(value, .notice) }
            })
        }
        // The system's own slider also follows the volume behind other apps. In front it would hide
        // the volume display, so it is only there in the background.
        tokens.append(center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.placeSlider() }
        })
        tokens.append(center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.systemSlider.removeFromSuperview() }
        })
        placeSlider()
        polling = Task { [weak self] in
            while !Task.isCancelled {
                self?.poll()
                try? await Task.sleep(for: .milliseconds(120))
            }
        }
    }

    func stop() {
        observation?.invalidate()
        observation = nil
        for token in tokens { NotificationCenter.default.removeObserver(token) }
        tokens = []
        polling?.cancel()
        polling = nil
        systemSlider.removeFromSuperview()
    }

    private func heard(_ volume: Float, _ source: VolumePresses.Source) {
        guard observation != nil, let change = presses.heard(volume, from: source) else { return }
        onPress?(change)
    }

    private func poll() {
        guard systemSlider.superview != nil, let slider = systemSlider.subviews.lazy.compactMap({ $0 as? UISlider }).first else { return }
        // It reads 0 until it knows the volume.
        if slider.value > 0 { heard(slider.value, .slider) }
    }

    private func placeSlider() {
        guard UIApplication.shared.applicationState == .background, systemSlider.superview == nil,
              let window = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).flatMap(\.windows).first else { return }
        systemSlider.alpha = 0.02
        systemSlider.isUserInteractionEnabled = false
        systemSlider.accessibilityElementsHidden = true
        window.addSubview(systemSlider)
    }
}

/// Speech collected from the synthesizer, so that it can be played by a player whose volume follows
/// the buttons. The synthesizer itself takes its volume only before it begins.
final class RenderedSpeech: @unchecked Sendable {
    private let lock = NSLock()
    private var samples = Data()
    private var sampleRate = 22_050.0
    private var isComplete = false

    /// Adds a piece. True once, when the empty piece that ends the speech has come.
    func take(_ buffer: AVAudioBuffer) -> Bool {
        guard let buffer = buffer as? AVAudioPCMBuffer else { return false }
        return lock.withLock {
            guard !isComplete else { return false }
            guard buffer.frameLength > 0 else {
                isComplete = !samples.isEmpty
                return isComplete
            }
            sampleRate = buffer.format.sampleRate
            let count = Int(buffer.frameLength), stride = buffer.stride
            for index in 0..<count {
                let value: Int16
                if let floats = buffer.floatChannelData { value = Int16(max(-1, min(1, floats[0][index * stride])) * 32_767) }
                else if let shorts = buffer.int16ChannelData { value = shorts[0][index * stride] }
                else if let longs = buffer.int32ChannelData { value = Int16(longs[0][index * stride] >> 16) }
                else { return false }
                withUnsafeBytes(of: value.littleEndian) { samples.append(contentsOf: $0) }
            }
            return false
        }
    }

    /// The speech as a sound file; nil when there is none.
    var wav: Data? {
        lock.withLock {
            guard !samples.isEmpty else { return nil }
            func bytes(_ value: UInt32) -> Data { withUnsafeBytes(of: value.littleEndian) { Data($0) } }
            func short(_ value: UInt16) -> Data { withUnsafeBytes(of: value.littleEndian) { Data($0) } }
            let rate = UInt32(sampleRate)
            var file = Data("RIFF".utf8) + bytes(UInt32(36 + samples.count)) + Data("WAVEfmt ".utf8)
            file += bytes(16) + short(1) + short(1)
            file += bytes(rate) + bytes(rate * 2) + short(2) + short(16)
            file += Data("data".utf8) + bytes(UInt32(samples.count)) + samples
            return file
        }
    }
}
