// Added for YQcontrol (2026).

import SwiftUI
import XCTest
@testable import Stardive

@MainActor
final class HistoryTests: XCTestCase {
    private let file = FileManager.default.temporaryDirectory.appending(path: "history-\(UUID().uuidString).json")

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: file)
        UserDefaults.standard.removeObject(forKey: History.keepsKey)
    }

    func testANewCommandChangesTheOneThatWasRunning() {
        let history = History(file: nil)
        history.began("open Maps", typed: false)
        history.began("no, Safari", typed: true)
        XCTAssertEqual(history.entries.map(\.text), ["no, Safari", "open Maps"])
        XCTAssertEqual(history.entries.map(\.state), [.running, .changed])
        history.stopped()
        XCTAssertEqual(history.entries.map(\.state), [.stopped, .changed])
        history.stopped()
        XCTAssertEqual(history.entries.map(\.state), [.stopped, .changed], "nothing is running any more")
    }

    func testItIsReadBackWithNothingLeftRunning() {
        let history = History(file: file)
        history.began("open Maps", typed: false)
        let again = History(file: file)
        XCTAssertEqual(again.entries.map(\.text), ["open Maps"])
        XCTAssertEqual(again.entries.map(\.state), [.stopped])
        XCTAssertEqual(again.entries.first?.id, history.entries.first?.id)
    }

    func testOldEntriesGoAndClearingRemovesTheFile() throws {
        let old = History.Entry(text: "long ago", at: .now.addingTimeInterval(-8 * 86_400), state: .done)
        let recent = History.Entry(text: "yesterday", at: .now.addingTimeInterval(-86_400), state: .done)
        try JSONEncoder().encode([recent, old]).write(to: file)
        let history = History(file: file)
        XCTAssertEqual(history.entries.map(\.text), ["yesterday"])
        history.clear()
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    func testNothingIsWrittenWhenTheUserDoesNotKeepIt() {
        UserDefaults.standard.set(false, forKey: History.keepsKey)
        let history = History(file: file)
        history.began("open Maps", typed: false)
        XCTAssertEqual(history.entries.count, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    func testTheFontsAndTheIconAreInTheApp() {
        for weight in [Font.YQWeight.medium, .semibold, .bold] {
            XCTAssertNotNil(UIFont(name: weight.rawValue, size: 12), weight.rawValue)
        }
        XCTAssertNotNil(Bundle.main.object(forInfoDictionaryKey: "CFBundleIcons"))
    }
}
