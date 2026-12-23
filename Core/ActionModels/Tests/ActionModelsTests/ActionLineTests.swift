import XCTest
import StardiveProtocol
@testable import ActionModels

final class ActionLineTests: XCTestCase {
    func testCanonicalGrammar() {
        let cases: [(String, Action)] = [
            ("tap 12", .tap(element: 12)),
            ("tap_xy 376 870", .tapPoint(x: 376, y: 870)),
            ("tap_xy 12.5 -3", .tapPoint(x: 12.5, y: -3)),
            (#"type "hello world""#, .type(text: "hello world")),
            ("enter", .enter),
            ("swipe up", .swipe(.up)),
            ("swipe left", .swipe(.left)),
            ("home", .home),
            (#"open "Calculator""#, .open(app: "Calculator")),
            ("wait 2", .wait(seconds: 2)),
            ("wait 0.5", .wait(seconds: 0.5)),
            (#"confirm "Send the message to Sam""#, .confirm(what: "Send the message to Sam")),
            (#"say "It is 56""#, .say(text: "It is 56")),
            (#"done "Calculated 7 x 8""#, .done(summary: "Calculated 7 x 8")),
            ("done", .done(summary: "")),
        ]
        for (line, action) in cases {
            XCTAssertEqual(ActionLine.parse(line), action, line)
        }
    }

    // YQcontrol's additions.
    func testMoreActions() {
        let cases: [(String, Action)] = [
            ("flick up", .flick(.up)),
            ("double_tap 4", .doubleTap(element: 4)),
            ("hold 4", .hold(element: 4)),
            ("drag 10 20 300.5 40", .drag(fromX: 10, fromY: 20, toX: 300.5, toY: 40)),
            ("back", .back),
            ("clear", .clearText),
            ("volume up 4", .volume(.up, steps: 4)),
            ("show control_center", .show(.controlCenter)),
            ("show app_switcher", .show(.appSwitcher)),
            (#"link "https://example.com/a?b=c""#, .link(url: "https://example.com/a?b=c")),
            (#"ask "Which app: Instagram or WhatsApp?""#, .ask(question: "Which app: Instagram or WhatsApp?")),
            (#"every 10 "scroll to the next video""#, .repeatEvery(seconds: 10, task: "scroll to the next video")),
            ("close_apps", .closeApps),
            ("turn_off", .turnOff),
            ("stick 120 300 120 240 1.5", .fingers([FingerPath(fromX: 120, fromY: 300, toX: 120, toY: 240)], seconds: 1.5)),
            ("both 120 300 120 240 600 200 700 200 2", .fingers([
                FingerPath(fromX: 120, fromY: 300, toX: 120, toY: 240), FingerPath(fromX: 600, fromY: 200, toX: 700, toY: 200),
            ], seconds: 2)),
            (#"play game "Blox Fruits""#, .play(.other(name: "Blox Fruits"))),
            (#"note "The blue button jumps""#, .note("The blue button jumps")),
            ("stick 90 780 90 700 3 tap 380 820 1.2", .fingers([
                FingerPath(fromX: 90, fromY: 780, toX: 90, toY: 700), FingerPath(fromX: 380, fromY: 820, toX: 380, toY: 820, start: 1.2, seconds: 0.12)
            ], seconds: 3)),
            (#"button "jump" 380 820"#, .control(GameControl(name: "jump", x: 380, y: 820))),
            ("grid 0 230 440 670 8 8", .grid(GameGrid(area: ScreenArea(left: 0, top: 230, right: 440, bottom: 670), columns: 8, rows: 8))),
            ("cell 3 5", .cell(column: 3, row: 5)),
            ("move 3 5 4 5", .moveCell(fromColumn: 3, fromRow: 5, toColumn: 4, toRow: 5)),
            ("play chess white", .play(.chess(asWhite: true, position: ""))),
            (#"play chess black "8/P7/8/8/8/5k2/8/7K w - - 0 1""#, .play(.chess(asWhite: false, position: "8/P7/8/8/8/5k2/8/7K w - - 0 1"))),
            (#"play tic_tac_toe 40 300 400 660 "M...T....""#, .play(.ticTacToe(ScreenArea(left: 40, top: 300, right: 400, bottom: 660), cells: "M...T...."))),
            (#"play connect_four 10 300 430 660 "......./M......""#, .play(.connectFour(ScreenArea(left: 10, top: 300, right: 430, bottom: 660), cells: "......./M......"))),
        ]
        for (line, action) in cases {
            XCTAssertEqual(ActionLine.parse(line), action, line)
            XCTAssertEqual(ActionLine.parse(ActionLine.format(action)), action, "read back: \(line)")
        }
        let tolerated: [(String, Action)] = [
            ("volume down", .volume(.down, steps: 1)), ("volume up 99", .volume(.up, steps: 16)),
            (#"every 2 minutes: "refresh""#, .repeatEvery(seconds: 120, task: "refresh")), ("drag 1,2 -> 3,4", .drag(fromX: 1, fromY: 2, toX: 3, toY: 4)),
            ("double-tap #7", .doubleTap(element: 7)), ("show Control Center", .show(.controlCenter)),
        ]
        for (line, action) in tolerated { XCTAssertEqual(ActionLine.parse(line), action, line) }
        for prose in ["back to the list", "show the menu", "volume is low", "hold on", "every time", "link", "drag it left", "clear the field first"] {
            XCTAssertNil(ActionLine.parse(prose), prose)
        }
        XCTAssertEqual(ModelCoordinates.normalized1000.toScreen(.drag(fromX: 500, fromY: 0, toX: 1000, toY: 500), width: 400, height: 800),
                       .drag(fromX: 200, fromY: 0, toX: 400, toY: 400))
    }

    func testBulletsNumberingAndMarkdown() {
        let cases: [(String, Action)] = [
            ("- tap 12", .tap(element: 12)),
            ("* tap 12", .tap(element: 12)),
            ("• tap 12", .tap(element: 12)),
            ("1. tap 12", .tap(element: 12)),
            ("2) tap 12", .tap(element: 12)),
            ("(3) tap 12", .tap(element: 12)),
            ("Step 4: tap 12", .tap(element: 12)),
            ("  - 5. `tap 12`", .tap(element: 12)),
            ("**tap 12**", .tap(element: 12)),
            ("`home`", .home),
            ("> enter", .enter),
            ("TAP 12", .tap(element: 12)),
            ("Swipe Down", .swipe(.down)),
        ]
        for (line, action) in cases {
            XCTAssertEqual(ActionLine.parse(line), action, line)
        }
    }

    func testTapVariants() {
        let cases: [(String, Action)] = [
            ("tap #12", .tap(element: 12)),
            ("tap [12]", .tap(element: 12)),
            ("tap(12)", .tap(element: 12)),
            ("tap <12>", .tap(element: 12)),
            ("tap: 12", .tap(element: 12)),
            ("tap 12.", .tap(element: 12)),
            ("tap 12 (the 7 key)", .tap(element: 12)),
            ("tap 12 - seven", .tap(element: 12)),
            ("tap 12 # Seven", .tap(element: 12)),
            (#"tap 12 "7""#, .tap(element: 12)),
            ("tap 376, 870", .tapPoint(x: 376, y: 870)),
            ("tap_xy 376, 870", .tapPoint(x: 376, y: 870)),
            ("tap_xy 376,870", .tapPoint(x: 376, y: 870)),
            ("tap_xy(376, 870)", .tapPoint(x: 376, y: 870)),
            ("tap_xy (376, 870).", .tapPoint(x: 376, y: 870)),
            ("tap_xy [376, 870]", .tapPoint(x: 376, y: 870)),
            ("tap_xy x=376 y=870", .tapPoint(x: 376, y: 870)),
            ("tap_xy x: 376, y: 870", .tapPoint(x: 376, y: 870)),
            ("tap_xy 376 870 (equals)", .tapPoint(x: 376, y: 870)),
            ("tap-xy 376 870", .tapPoint(x: 376, y: 870)),
            ("TAP_XY 376 870", .tapPoint(x: 376, y: 870)),
        ]
        for (line, action) in cases {
            XCTAssertEqual(ActionLine.parse(line), action, line)
        }
    }

    func testQuotes() {
        let cases: [(String, Action)] = [
            ("type 'hello'", .type(text: "hello")),
            ("type “hello”", .type(text: "hello")),
            ("type ‘hello’", .type(text: "hello")),
            ("type “hello\"", .type(text: "hello")),
            (#"type "say \"hi\" now""#, .type(text: #"say "hi" now"#)),
            (#"type "back\\slash""#, .type(text: #"back\slash"#)),
            (#"type "two\nlines""#, .type(text: "two\nlines")),
            (#"type "C:\temp""#, .type(text: #"C:\temp"#)),
            (#"say "The film "Dune" is on""#, .say(text: #"The film "Dune" is on"#)),
            ("say 'It's 56'", .say(text: "It's 56")),
            ("say ‘It’s 56’", .say(text: "It’s 56")),
            (#"type "she said 'no'""#, .type(text: "she said 'no'")),
            (#"type """#, .type(text: "")),
            (#"type "  spaced  ""#, .type(text: "  spaced  ")),
            (#"type "unterminated"#, .type(text: "unterminated")),
            (#"type("in parens")"#, .type(text: "in parens")),
            (#"type: "after colon""#, .type(text: "after colon")),
            (#"type "hello"."#, .type(text: "hello")),
            (#"type "a (b)""#, .type(text: "a (b)")),
            (#"open "Safari"."#, .open(app: "Safari")),
            (#"confirm """#, .confirm(what: "")),
        ]
        for (line, action) in cases {
            XCTAssertEqual(ActionLine.parse(line), action, line)
        }
    }

    func testBareTextArguments() {
        let cases: [(String, Action)] = [
            ("open Safari", .open(app: "Safari")),
            ("open Safari.", .open(app: "Safari")),
            ("say It is 56.", .say(text: "It is 56")),
            ("done.", .done(summary: "")),
            ("Done!", .done(summary: "")),
            ("done: Calculated", .done(summary: "Calculated")),
            ("confirm", .confirm(what: "")),
            ("confirm Pay 5 dollars", .confirm(what: "Pay 5 dollars")),
            ("wait", .wait(seconds: 1)),
            ("wait 2s", .wait(seconds: 2)),
            ("wait 1.5 seconds.", .wait(seconds: 1.5)),
            ("swipe 'up'", .swipe(.up)),
            ("swipe(up)", .swipe(.up)),
            ("home.", .home),
            ("enter()", .enter),
        ]
        for (line, action) in cases {
            XCTAssertEqual(ActionLine.parse(line), action, line)
        }
    }

    func testLinesThatAreNotActions() {
        let lines = [
            "", "   ", "```", "```text", "Here are the actions:", "Sure!", "<think>",
            "tap 12 would be the 7 key", "tap the 7 key", "Type the number", "type hello",
            "Enter the number", "home screen", "tap 0", "tap", "tap_xy 376", "swipe sideways",
            "swipe up to see more", "wait for the page", "open", "say", "tapped 12", "tap12",
            "12", "7 times 8 is 56", "Thinking: tap 12",
        ]
        for line in lines {
            XCTAssertNil(ActionLine.parse(line), line)
        }
    }

    func testFormatIsCanonicalAndRoundTrips() {
        let actions: [Action] = [
            .tap(element: 3), .tapPoint(x: 376, y: 870), .tapPoint(x: 10.5, y: -2), .type(text: #"a "quoted" \ line"# + "\nnext"),
            .enter, .swipe(.right), .home, .open(app: "Calculator"), .wait(seconds: 1.5),
            .confirm(what: "Delete the alarm"), .say(text: "It's 56"), .done(summary: "Done it"), .done(summary: ""),
        ]
        XCTAssertEqual(ActionLine.format(.tapPoint(x: 376, y: 870)), "tap_xy 376 870")
        XCTAssertEqual(ActionLine.format(.type(text: #"say "hi""#)), #"type "say \"hi\"""#)
        XCTAssertEqual(ActionLine.format(.done(summary: "")), "done")
        for action in actions {
            XCTAssertEqual(ActionLine.parse(ActionLine.format(action)), action, ActionLine.format(action))
        }
    }

    func testGamesAndFingersAsModelsWriteThem() {
        XCTAssertEqual(ActionLine.parse("play chess"), .play(.chess(asWhite: nil, position: "")))
        XCTAssertEqual(ActionLine.parse("- play chess (white)"), .play(.chess(asWhite: true, position: "")))
        XCTAssertEqual(ActionLine.parse(#"play tic-tac-toe 40, 300, 400, 660 "M.. .T. ...""#),
                       .play(.ticTacToe(ScreenArea(left: 40, top: 300, right: 400, bottom: 660), cells: "M.. .T. ...")))
        XCTAssertNil(ActionLine.parse("play the video"))
        XCTAssertNil(ActionLine.parse("stick 120 300 120 240"))
        XCTAssertNil(ActionLine.parse("stick 1 2 3 4 5 6 7 8"), "three numbers more, but no tap")
        XCTAssertNil(ActionLine.parse("cell 0 5"))
        XCTAssertNil(ActionLine.parse("move 3 5"))
        XCTAssertNil(ActionLine.parse("move the red one"))
        XCTAssertNil(ActionLine.parse("grid 0 230 440 670"))
        XCTAssertEqual(ActionLine.parse("cell 3, 5 (the red 2)"), .cell(column: 3, row: 5))
        XCTAssertEqual(ActionLine.parse("move 3,5 -> 4,5"), .moveCell(fromColumn: 3, fromRow: 5, toColumn: 4, toRow: 5))
        XCTAssertNil(ActionLine.parse("both 120 300 120 240 2"))
        XCTAssertEqual(ActionLine.parse("stick 1 2 3 4 500"), .fingers([FingerPath(fromX: 1, fromY: 2, toX: 3, toY: 4)], seconds: 10), "no longer than ten seconds")
    }

    func testFingersAndBoardsFollowTheModelsOwnCoordinates() {
        let space = ModelCoordinates.normalized1000
        XCTAssertEqual(space.toScreen(.fingers([FingerPath(fromX: 100, fromY: 500, toX: 100, toY: 250)], seconds: 1), width: 900, height: 400),
                       .fingers([FingerPath(fromX: 90, fromY: 200, toX: 90, toY: 100)], seconds: 1))
        XCTAssertEqual(space.toScreen(.play(.ticTacToe(ScreenArea(left: 0, top: 250, right: 1000, bottom: 750), cells: "x")), width: 440, height: 956),
                       .play(.ticTacToe(ScreenArea(left: 0, top: 239, right: 440, bottom: 717), cells: "x")))
    }
}
