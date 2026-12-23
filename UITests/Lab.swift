// Added for YQcontrol (2026). Uses the helper's own ScreenTurn.swift.
import XCTest

final class TouchLab: XCTestCase {
    private func log(_ text: String) { print("LAB " + text) }
    private func now() -> Double { ProcessInfo.processInfo.systemUptime }

    private func open() -> XCUIApplication {
        let app = XCUIApplication()
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        XCTAssert(app.staticTexts["log"].waitForExistence(timeout: 20))
        sleep(1)
        ScreenTurn.current = ScreenTurn.side(of: app)
        ScreenTurn.size = XCUIScreen.main.screenshot().image.size
        return app
    }

    private func stick(_ seconds: Double, up: CGFloat = 60) -> XCSynthesizedEventRecord {
        let record = XCSynthesizedEventRecord(name: "walk")
        record.add(ScreenTurn.finger(from: CGPoint(x: 120, y: 300), to: CGPoint(x: 120, y: 300 - up), seconds: seconds))
        return record
    }

    private func tap(_ x: CGFloat) -> XCSynthesizedEventRecord {
        let record = XCSynthesizedEventRecord(name: "jump")
        record.add(ScreenTurn.finger(from: CGPoint(x: x, y: 250), to: CGPoint(x: x, y: 250), seconds: 0.1))
        return record
    }

    /// Whether the picture shows the red ground that the app has while a finger is down.
    private func isRed(_ image: UIImage) -> Bool {
        var pixel = [UInt8](repeating: 0, count: 4)
        let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(image.cgImage!, in: CGRect(x: -100, y: -100, width: image.cgImage!.width, height: image.cgImage!.height))
        return pixel[0] > 180 && pixel[2] < 120
    }

    /// The helper's own hands: walking for as long as sticks come, looking and jumping meanwhile.
    func testHandsGoOn() throws {
        let app = open()
        let began = now()
        for turn in 0..<3 {
            let record = XCSynthesizedEventRecord(name: "walk")
            record.add(ScreenTurn.finger(from: CGPoint(x: 120, y: 300), to: CGPoint(x: 120, y: 240 - CGFloat(turn) * 5), seconds: 2))
            if turn == 1 { record.add(ScreenTurn.finger(from: CGPoint(x: 700, y: 250), to: CGPoint(x: 700, y: 250), start: 1, seconds: 0.12)) }
            Hands.shared.add(record)
        }
        log("hands: three sticks handed over after \(String(format: "%.2f", now() - began)) s")
        for _ in 0..<6 {
            let t = now()
            let image = XCUIScreen.main.screenshot().image
            log("hands: picture at \(String(format: "%.2f", t - began)) took \(String(format: "%.2f", now() - t)) s, finger down on it: \(isRed(image))")
            usleep(600_000)
        }
        Hands.shared.rest(upTo: 10)
        log("hands: at rest after \(String(format: "%.2f", now() - began)) s")
        let t = now()
        try tap(600).synthesize()
        log("hands: a tap right afterwards took \(String(format: "%.2f", now() - t)) s")
        usleep(500_000)
        let label = app.staticTexts["log"].label
        log("hands: \(label)")
        XCTAssertTrue(label.contains("most 2:"), "a jump within the walk")
        XCTAssertTrue(label.contains("600,250"), "the tap afterwards")
        XCTAssertEqual(label.components(separatedBy: " | ").count, 5)

        // Called off: only the stick that is down goes on to its end.
        for _ in 0..<3 { Hands.shared.add(stick(2)) }
        usleep(300_000)
        let stopped = now()
        Hands.shared.clear()
        Hands.shared.rest()
        log("hands: called off, at rest after \(String(format: "%.2f", now() - stopped)) s")
        XCTAssertLessThan(now() - stopped, 3)
        app.terminate()
    }
}
