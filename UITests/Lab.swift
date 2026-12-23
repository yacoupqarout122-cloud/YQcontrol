import XCTest
final class Lab: XCTestCase {
    func say(_ s: String) { print("LAB " + s) }
    func finger(_ a: CGPoint, _ b: CGPoint, _ start: Double, _ hold: Double) -> XCPointerEventPath {
        let p = XCPointerEventPath(forTouchAt: a, offset: start); p.pressDown(atOffset: start)
        for i in 1...10 { let t = Double(i) / 10, e = t * t * t * (10 - 15 * t + 6 * t * t)
            p.move(to: CGPoint(x: a.x + (b.x - a.x) * e, y: a.y + (b.y - a.y) * e), atOffset: start + 0.25 * t) }
        p.liftUp(atOffset: start + hold); return p }
    func orientation(_ a: XCUIApplication) -> Int { (a.value(forKey: "interfaceOrientation") as? NSNumber)?.intValue ?? -1 }
    func testLab() throws {
        let app = XCUIApplication(); app.launch()
        let log = app.staticTexts["log"]; XCTAssert(log.waitForExistence(timeout: 20))
        let board = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for (n, a) in [("app", app), ("springboard", board)] { say("\(n) frame \(a.frame) orientation \(orientation(a))") }
        let shot = XCUIScreen.main.screenshot().image
        say("shot size \(shot.size) scale \(shot.scale) imageOrientation \(shot.imageOrientation.rawValue) pixels \(shot.cgImage!.width)x\(shot.cgImage!.height)")
        say("device orientation \(XCUIDevice.shared.orientation.rawValue)")
        say("has orientation init \(XCSynthesizedEventRecord.instancesRespond(to: NSSelectorFromString("initWithName:interfaceOrientation:")))")
        func run(_ name: String, _ r: XCSynthesizedEventRecord) {
            r.add(finger(CGPoint(x: 120, y: 300), CGPoint(x: 120, y: 240), 0, 1.5))
            r.add(finger(CGPoint(x: 600, y: 200), CGPoint(x: 700, y: 200), 0.4, 0.8))
            do { try r.synthesize() } catch { say("\(name) error \(error)") }
            usleep(400_000); say("\(name) -> \(log.label)")
            app.terminate(); app.launch(); _ = log.waitForExistence(timeout: 20)
        }
        run("plain", XCSynthesizedEventRecord(name: "a"))
        run("with app orientation", XCSynthesizedEventRecord(name: "b", interfaceOrientation: UIInterfaceOrientation(rawValue: orientation(app))!))
        run("with portrait", XCSynthesizedEventRecord(name: "c", interfaceOrientation: .portrait))
        app.coordinate(withNormalizedOffset: .init(dx: 0, dy: 0)).withOffset(.init(dx: 150, dy: 250)).tap(); say("public tap at 150,250 -> \(log.label)")
        let t = Date(); for _ in 0..<10 { _ = orientation(app) }; say("orientation read \(Date().timeIntervalSince(t) * 100) ms each")
    }
}
