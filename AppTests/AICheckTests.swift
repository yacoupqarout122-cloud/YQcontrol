// Added for YQcontrol (2026).

import ActionModels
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
        XCTAssertEqual(ChessVision.read(image, board).pieces, [Character?](repeating: nil, count: 64))
    }

    private struct Shooter: ActionModel {
        let name = "test"
        let taps: [CGPoint]
        func actions(for request: ModelRequest) -> AsyncThrowingStream<ModelEvent, Error> {
            AsyncThrowingStream { out in
                for tap in taps { out.yield(.action(.tapPoint(x: tap.x, y: tap.y))) }
                out.finish()
            }
        }
    }

    /// An AI that writes 0 to 1000 is told from one that writes points, and from one that sees nothing.
    func testFindsOutHowAnAIAims() async throws {
        let points = [CGPoint(x: 334, y: 247), CGPoint(x: 88, y: 766)], thousand = [CGPoint(x: 750, y: 262), CGPoint(x: 205, y: 795)]
        func run(_ taps: [CGPoint], _ writes: ModelCoordinates) async throws -> AimTest.Result { try await AimTest.run(Shooter(taps: taps), writes: writes) }
        let good = try await run(points, .points)
        XCTAssertEqual(good, .hits(off: 6))
        let other = try await run(thousand, .points)
        XCTAssertEqual(other, .hitsIn(.normalized1000, off: 0))
        // Read as 0 to 1000 although it writes points: 334 of 1000 is 147 points.
        let back = try await run(points.map { CGPoint(x: $0.x * 0.44, y: $0.y * 0.956) }, .normalized1000)
        XCTAssertEqual(back, .hitsIn(.points, off: 6))
        let blind = try await run([CGPoint(x: 220, y: 478), CGPoint(x: 220, y: 478)], .points)
        XCTAssertEqual(blind, .misses)
        let silent = try await run([], .points)
        XCTAssertEqual(silent, .misses)

        let defaults = try XCTUnwrap(UserDefaults(suiteName: "aim-\(UUID().uuidString)"))
        XCTAssertNil(AimTest.known("a/b", in: defaults))
        AimTest.keep(blind, for: "a/b", writes: .points, in: defaults)
        XCTAssertNil(AimTest.known("a/b", in: defaults))
        AimTest.keep(other, for: "a/b", writes: .points, in: defaults)
        XCTAssertEqual(AimTest.known("a/b", in: defaults), .normalized1000)
        AimTest.keep(good, for: "a/b", writes: .points, in: defaults)
        XCTAssertEqual(AimTest.known("a/b", in: defaults), .points)
    }
}
