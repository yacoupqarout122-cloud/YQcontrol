// Added for YQcontrol (2026).

import XCTest
@testable import AgentLoop

final class SpokenCommandTests: XCTestCase {
    func testRemarksAreNotTasks() {
        for remark in ["Stop.", "cancel that", "um", "okay, keep going"] { XCTAssertTrue(SpokenCommand.isRemark(remark), remark) }
        for task in ["open Maps", "go home", "stop the timer", "continue the video"] { XCTAssertFalse(SpokenCommand.isRemark(task), task) }
    }

    func testOnlyStopEndsAtOnceAndSentencesAreHeardToTheEnd() {
        for stop in ["stop", "No, stop", "\u{0648}\u{0642}\u{0641}"] { XCTAssertEqual(SpokenCommand.silence(after: stop), 0.4, stop) }
        XCTAssertEqual(SpokenCommand.silence(after: "Scroll down"), 1)
        XCTAssertEqual(SpokenCommand.silence(after: "open Camera", isComplete: { $0 == "open Camera" }), 1)
        XCTAssertEqual(SpokenCommand.silence(after: "find coffee near me"), 1.5)
        XCTAssertEqual(SpokenCommand.silence(after: "open Maps and"), 2.4)
        XCTAssertEqual(SpokenCommand.silence(after: "text mom saying"), 2.4)
        XCTAssertEqual(SpokenCommand.silence(after: "find coffee near me", patience: 2), 3)
        XCTAssertEqual(SpokenCommand.silence(after: "stop", patience: 2), 0.4, "a stop never waits")
    }
}
