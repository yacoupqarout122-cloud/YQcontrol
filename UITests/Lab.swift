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

    private func during(_ name: String, _ start: (@escaping () -> Void) -> Void) {
        let app = open()
        let ended = expectation(description: "ended")
        let began = now()
        start { ended.fulfill() }
        log("\(name): started after \(String(format: "%.2f", now() - began)) s")
        usleep(1_000_000)
        for _ in 0..<3 {
            let t = now()
            let image = XCUIScreen.main.screenshot().image
            log("\(name): picture at \(String(format: "%.2f", t - began)) took \(String(format: "%.2f", now() - t)) s, finger down on it: \(isRed(image))")
        }
        for x in [600.0, 700.0] {
            let t = now()
            let raised = ObjCException.catching { do { try self.tap(x).synthesize() } catch { self.log("tap error \(error)") } }
            log("\(name): tap at \(String(format: "%.2f", t - began)) took \(String(format: "%.2f", now() - t)) s \(raised ?? "")")
        }
        wait(for: [ended], timeout: 20)
        usleep(500_000)
        log("\(name): \(app.staticTexts["log"].label)")
        app.terminate()
    }

    func testA_BackgroundThread() {
        during("thread") { done in
            DispatchQueue.global(qos: .userInitiated).async {
                _ = ObjCException.catching { do { try self.stick(4).synthesize() } catch { self.log("stick error \(error)") } }
                done()
            }
        }
    }

    func testB_Completion() {
        during("completion") { done in
            guard let hands = XCUIDevice.shared.value(forKey: "eventSynthesizer") as? NSObject else { self.log("no synthesizer"); return done() }
            let selector = NSSelectorFromString("synthesizeEvent:completion:")
            guard hands.responds(to: selector) else { self.log("no such method"); return done() }
            let block: @convention(block) (Bool, NSError?) -> Void = { ok, error in
                if let error { self.log("completion error \(error)") }
                done()
            }
            typealias Call = @convention(c) (NSObject, Selector, AnyObject, AnyObject) -> Void
            let call = unsafeBitCast(hands.method(for: selector), to: Call.self)
            _ = ObjCException.catching { call(hands, selector, self.stick(4), block as AnyObject) }
        }
    }

    /// One stick after the other: how long is nobody at the joystick?
    func testC_Chain() {
        let app = open()
        let queue = DispatchQueue(label: "sticks")
        let ended = expectation(description: "ended")
        for turn in 0..<4 {
            queue.async {
                _ = ObjCException.catching { try? self.stick(1.5, up: 60 + CGFloat(turn) * 5).synthesize() }
                if turn == 3 { ended.fulfill() }
            }
        }
        usleep(700_000)
        let t = now()
        _ = XCUIScreen.main.screenshot()
        log("chain: picture took \(String(format: "%.2f", now() - t)) s")
        wait(for: [ended], timeout: 30)
        usleep(500_000)
        log("chain: \(app.staticTexts["log"].label)")
        app.terminate()
    }
}
