// Added for YQcontrol (2026).

import AVFoundation
import XCTest
@testable import Stardive

final class HearingTests: XCTestCase {
    override func tearDown() {
        for key in [SpokenLanguage.key, Patience.key] { UserDefaults.standard.removeObject(forKey: key) }
    }

    func testEnglishAloneUntilTheUserHasChosen() {
        XCTAssertNil(SpokenLanguage.chosen)
        XCTAssertEqual(SpokenLanguage.current, .english)
        UserDefaults.standard.set(SpokenLanguage.both.rawValue, forKey: SpokenLanguage.key)
        XCTAssertEqual(SpokenLanguage.current.codes, ["en", "ar"])
        XCTAssertEqual(SpokenLanguage.arabic.appleLocale.identifier, "ar-SA")
        XCTAssertEqual(SpokenLanguage.both.appleLocale.identifier, "en-US")
    }

    func testPatience() {
        XCTAssertEqual(Patience.current, .normal)
        XCTAssertLessThan(Patience.quick.factor, Patience.normal.factor)
        XCTAssertGreaterThan(Patience.patient.factor, Patience.normal.factor)
    }

    func testAPressOfAVolumeButtonCountsOnceHoweverItIsReported() {
        var presses = VolumePresses()
        let now = Date.now
        XCTAssertNil(presses.heard(0.5, from: .session, at: now), "the volume there was")
        XCTAssertNil(presses.heard(0.5, from: .slider, at: now))
        XCTAssertEqual(presses.heard(0.44, from: .session, at: now + 1), .down)
        XCTAssertNil(presses.heard(0.44, from: .slider, at: now + 1.1), "the same press")
        XCTAssertEqual(presses.heard(0.38, from: .session, at: now + 1.15), .down, "the button is held")
        XCTAssertEqual(presses.heard(0.5, from: .slider, at: now + 3), .up)
        XCTAssertEqual(presses.heard(0, from: .notice, at: now + 5), .down)
        XCTAssertEqual(presses.heard(0, from: .notice, at: now + 6), .down, "already silent, still a press")
        XCTAssertEqual(presses.heard(1, from: .notice, at: now + 8), .up)
    }

    func testTheButtonsTurnTheVoiceDownAndUpWithinLimits() {
        defer { UserDefaults.standard.removeObject(forKey: VoiceVolume.key) }
        XCTAssertEqual(VoiceVolume.gain, 1)
        VoiceVolume.turn(.down)
        XCTAssertLessThan(VoiceVolume.gain, 0.85)
        for _ in 0..<20 { VoiceVolume.turn(.down) }
        XCTAssertEqual(VoiceVolume.level, 0.1, accuracy: 0.001)
        for _ in 0..<20 { VoiceVolume.turn(.up) }
        XCTAssertEqual(VoiceVolume.level, 1, accuracy: 0.001)
    }

    func testCollectedSpeechPlaysAsASound() throws {
        for kind in [AVAudioCommonFormat.pcmFormatInt16, .pcmFormatFloat32] {
            let format = try XCTUnwrap(AVAudioFormat(commonFormat: kind, sampleRate: 22_050, channels: 1, interleaved: false))
            let piece = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 11_025))
            let speech = RenderedSpeech()
            XCTAssertNil(speech.wav)
            XCTAssertFalse(speech.take(piece), "empty before anything was said")
            piece.frameLength = 11_025
            XCTAssertFalse(speech.take(piece))
            XCTAssertFalse(speech.take(piece))
            piece.frameLength = 0
            XCTAssertTrue(speech.take(piece))
            XCTAssertFalse(speech.take(piece), "it ends once")
            XCTAssertEqual(try AVAudioPlayer(data: XCTUnwrap(speech.wav)).duration, 1, accuracy: 0.01)
        }
    }

    func testTheGateKeepsTheMicrophoneFromHearingTheVoice() {
        let gate = MicGate()
        XCTAssertTrue(gate.isOpen)
        gate.close()
        XCTAssertFalse(gate.isOpen)
        gate.open()
        XCTAssertTrue(gate.isOpen)
    }

    @MainActor
    func testWhatNeededNoTurnIsDoneWhenListeningGoesOn() {
        let history = History(file: nil)
        history.began("volume up", typed: false)
        history.settled()
        XCTAssertEqual(history.entries.first?.state, .done)
        XCTAssertEqual(history.entries.first?.summary, "Done")
    }
}
