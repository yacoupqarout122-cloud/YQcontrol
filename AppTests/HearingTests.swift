// Added for YQcontrol (2026).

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
