// Added for YQcontrol (2026). Uses the helper's own ScreenTurn.swift.
import XCTest

final class TouchLab: XCTestCase {
    private func log(_ text: String) { print("LAB " + text) }

    /// A thumb on the joystick and another one turning the camera, on both sides a phone can lie on.
    func testWalksAndTurnsTheCameraAtOnce() throws {
        for (device, name) in [(UIDeviceOrientation.landscapeLeft, "left"), (.landscapeRight, "right")] {
            let app = XCUIApplication()
            XCUIDevice.shared.orientation = device
            app.launch()
            let text = app.staticTexts["log"]
            XCTAssert(text.waitForExistence(timeout: 20))
            sleep(1)
            let picture = XCUIScreen.main.screenshot().image
            XCTAssertGreaterThan(picture.size.width, picture.size.height, "the picture shows that the screen is wide")
            ScreenTurn.current = ScreenTurn.side(of: app)
            ScreenTurn.size = picture.size
            log("phone on its \(name) side: orientation \(ScreenTurn.current.rawValue), \(Int(picture.size.width))x\(Int(picture.size.height))")

            let record = XCSynthesizedEventRecord(name: "walk and look")
            record.add(ScreenTurn.finger(from: CGPoint(x: 120, y: 300), to: CGPoint(x: 120, y: 240), seconds: 1.5))
            record.add(ScreenTurn.finger(from: CGPoint(x: 600, y: 200), to: CGPoint(x: 700, y: 200), start: 0.4, seconds: 0.8))
            try record.synthesize()
            usleep(500_000)
            log(text.label)
            XCTAssertTrue(text.label.contains("most 2:"), "two fingers at the same time")
            XCTAssertTrue(text.label.contains("600,200>700,2"), "the camera finger")
            XCTAssertTrue(text.label.contains("120,300>120,2"), "the joystick finger")
            app.terminate()
        }
    }
}
