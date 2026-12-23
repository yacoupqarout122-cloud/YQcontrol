// Added for YQcontrol (2026).

import AgentLoop
import GameBrains
import StardiveProtocol
import UIKit
import XCTest
@testable import Stardive

final class AICheckTests: XCTestCase {
    func testReadsTheAccount() {
        func state(_ status: Int, _ body: String) -> AICheck.Line.State { AICheck.account(status: status, data: Data(body.utf8)) }
        XCTAssertEqual(state(200, #"{"data":{"limit_remaining":4.5,"is_free_tier":false}}"#), .good("Works. $4.50 left on this key"))
        XCTAssertEqual(state(200, #"{"data":{"limit_remaining":0}}"#), .bad("This key has reached its spending limit."))
        XCTAssertEqual(state(200, #"{"data":{"limit_remaining":null,"is_free_tier":true}}"#), .good("Works. No credit bought yet: only free AIs answer"))
        XCTAssertEqual(state(200, #"{"data":{"limit_remaining":null,"is_free_tier":false}}"#), .good("Works"))
        XCTAssertEqual(state(401, ""), .bad(ModelTrouble.keyRefused.advice))
    }

    private struct Answers: ActionModel {
        let name = "test"
        let action: Action
        func actions(for request: ModelRequest) -> AsyncThrowingStream<ModelEvent, Error> {
            AsyncThrowingStream { $0.yield(.action(action)); $0.finish() }
        }
    }

    func testTellsARightAnswerFromAWrongOne() async {
        guard case .good = await AICheck.ask(Answers(action: .tap(element: 2))) else { return XCTFail("the right button") }
        guard case .bad = await AICheck.ask(Answers(action: .tap(element: 1))) else { return XCTFail("the wrong button") }
    }

    /// The picture of a board comes out of a real JPEG as it went in.
    func testDecodesAJPEG() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let jpeg = UIGraphicsImageRenderer(size: CGSize(width: 440, height: 956), format: format).jpegData(withCompressionQuality: 0.5) { context in
            for cell in 0..<64 {
                ((cell % 8 + cell / 8) % 2 == 0 ? UIColor(red: 0.92, green: 0.93, blue: 0.82, alpha: 1) : UIColor(red: 0.47, green: 0.58, blue: 0.34, alpha: 1)).setFill()
                context.fill(CGRect(x: cell % 8 * 55, y: 230 + cell / 8 * 55, width: 55, height: 55))
            }
        }
        let image = try XCTUnwrap(ScreenPicture.decode(jpeg))
        XCTAssertEqual([image.width, image.height], [440, 956])
        let board = try XCTUnwrap(ChessVision.findBoard(in: image))
        XCTAssertEqual(board.x, 0, accuracy: 2)
        XCTAssertEqual(board.y, 230, accuracy: 2)
        XCTAssertEqual(board.cellWidth, 55, accuracy: 0.6)
        XCTAssertEqual(ChessVision.read(image, board), [Side?](repeating: nil, count: 64))
    }
}
