// Added for YQcontrol (2026).

import XCTest
@testable import AgentLoop

final class SpokenCommandTests: XCTestCase {
    func testRemarksAreNotTasks() {
        for remark in ["Stop.", "cancel that", "um", "okay, keep going"] { XCTAssertTrue(SpokenCommand.isRemark(remark), remark) }
        for task in ["open Maps", "go home", "stop the timer", "continue the video"] { XCTAssertFalse(SpokenCommand.isRemark(task), task) }
    }

    func testClearCommandsEndSoonAndHangingSentencesLate() {
        XCTAssertEqual(SpokenCommand.silence(after: "stop"), 0.45)
        XCTAssertEqual(SpokenCommand.silence(after: "Scroll down"), 0.45)
        XCTAssertEqual(SpokenCommand.silence(after: "open Camera", isComplete: { $0 == "open Camera" }), 0.45)
        XCTAssertEqual(SpokenCommand.silence(after: "find coffee near me"), 0.9)
        XCTAssertEqual(SpokenCommand.silence(after: "open Maps and"), 1.5)
        XCTAssertEqual(SpokenCommand.silence(after: "text mom saying"), 1.5)
    }
}
