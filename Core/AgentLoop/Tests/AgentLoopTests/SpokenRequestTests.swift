// Added for YQcontrol (2026).

import XCTest
import StardiveProtocol
@testable import AgentLoop

/// What the loop understands by itself, in English and Arabic.
final class SpokenRequestTests: XCTestCase {
    func testWhatFollowsAStop() {
        let stops: [(String, String)] = [
            ("stop", ""), ("No, stop!", ""), ("okay stop stop", ""), ("stop scrolling now", ""), ("Hey, can you stop", ""), ("stop the loop", ""),
            ("stop and scroll back up", "scroll back up"), ("Stop, open Instagram", "open Instagram"),
            ("stop it and then go home", "go home"), ("stop, no, WhatsApp", "no, WhatsApp"),
            ("وقف", ""), ("خلاص، وقّف", ""), ("وقف وارجع فوق", "ارجع فوق"), ("توقف افتح الكاميرا", "افتح الكاميرا"),
        ]
        for (heard, rest) in stops {
            XCTAssertEqual(LocalCommand.afterStop(heard), rest, heard)
        }
        for heard in ["stop the timer", "cancel my alarm for tomorrow", "don't stop", "open Maps", "I don't want you to stop", "لا توقف", "never mind"] {
            XCTAssertNil(LocalCommand.afterStop(heard), heard)
        }
    }

    func testAStopIsHeardOverAVideo() {
        XCTAssertEqual(LocalCommand.afterStop("welcome back guys today stop", anywhere: true), "")
        XCTAssertEqual(LocalCommand.afterStop("and that is why stop and scroll back up", anywhere: true), "scroll back up")
        XCTAssertNil(LocalCommand.afterStop("we will not stop", anywhere: true))
        for heard in ["welcome back to my channel", "this is the best day ever", "um", "مرحبا يا شباب"] {
            XCTAssertFalse(LocalCommand.isAddressed(heard), heard)
        }
        for heard in ["stop", "like this video", "return to the loop", "volume up", "can you open Safari", "ارفع الصوت", "كمل"] {
            XCTAssertTrue(LocalCommand.isAddressed(heard), heard)
        }
    }

    func testVolume() {
        let volumes: [(String, VolumeChange, Int)] = [
            ("volume up", .up, 2), ("Turn the volume down.", .down, 2), ("raise the volume by 5", .up, 5), ("louder please", .up, 2),
            ("turn the volume all the way up", .up, 16), ("volume down three times", .down, 3), ("ارفع الصوت", .up, 2), ("وطّي الصوت شوي", .down, 2),
        ]
        for (heard, change, steps) in volumes {
            XCTAssertEqual(LocalCommand(utterance: heard), .volume(change, steps: steps), heard)
        }
        for heard in ["volume to 50 percent", "set the volume to 3", "scroll up", "turn it up", "play the sound"] {
            if case .volume? = LocalCommand(utterance: heard) { XCTFail(heard) }
        }
    }

    func testClosingEverything() {
        for heard in ["Remove all the background apps", "close all apps", "close all my open apps please", "swipe up and remove all the apps",
                      "سكّر كل التطبيقات", "اغلق جميع التطبيقات"] {
            XCTAssertEqual(LocalCommand(utterance: heard), .closeApps, heard)
        }
        for heard in ["turn yourself off", "Turn off.", "turn off itself", "اطفي نفسك"] {
            XCTAssertEqual(LocalCommand(utterance: heard), .turnOff, heard)
        }
        for heard in ["close the app", "close the open app", "open all apps", "delete the app", "turn off the lights", "close Instagram"] {
            XCTAssertNil(LocalCommand(utterance: heard), heard)
        }
    }

    func testArabicCommands() {
        XCTAssertEqual(LocalCommand(utterance: "وقّف"), .stop)
        XCTAssertEqual(LocalCommand(utterance: "خلاص، بس"), .stop)
        XCTAssertEqual(LocalCommand(utterance: "ارجع للشاشة الرئيسية"), .home)
        XCTAssertEqual(LocalCommand(utterance: "انزل تحت"), .scrollDown)
        XCTAssertTrue(LocalCommand.onlyCarriesOn("كمّل"))
        XCTAssertTrue(LocalCommand.onlyCarriesOn("طيب، ارجع للوب"))
        XCTAssertTrue(LocalCommand.corrects("لا، انستغرام"))
        XCTAssertFalse(LocalCommand.corrects("افتح انستغرام"))
    }

    func testRepeatRequests() {
        let loops: [(String, Double, String)] = [
            ("Every 10 seconds, scroll to another video.", 10, "scroll to another video"),
            ("every ten seconds scroll to the next video in a loop", 10, "scroll to the next video"),
            ("scroll to the next video every 5 seconds until I say stop", 5, "scroll to the next video"),
            ("please like the post every half a minute", 30, "like the post"),
            ("I want you to refresh the page every forty five seconds", 45, "refresh the page"),
            ("every minute check for new messages", 60, "check for new messages"),
            ("كل 10 ثواني اسحب للفيديو التالي", 10, "اسحب للفيديو التالي"),
            ("كل عشر ثوانٍ انتقل للفيديو التالي", 10, "انتقل للفيديو التالي"),
            ("انزل تحت كل ثانيتين", 2, "انزل تحت"),
        ]
        for (heard, seconds, task) in loops {
            XCTAssertEqual(RepeatRequest.read(heard), RepeatRequest(seconds: seconds, task: task), heard)
        }
        for heard in ["open TikTok and scroll every 10 seconds", "open TikTok and every 10 seconds scroll", "close every app",
                      "every 10 seconds", "like every second video", "set a timer for 10 seconds", "كل التطبيقات"] {
            XCTAssertNil(RepeatRequest.read(heard), heard)
        }
    }

    func testMovesThatNeedNoModel() {
        let moves: [(String, Action)] = [
            ("scroll to another video", .flick(.up)), ("go to the next reel", .flick(.up)), ("skip the video", .flick(.up)),
            ("go back to the previous video", .flick(.down)), ("swipe up", .flick(.up)), ("swipe down", .flick(.down)), ("swipe left", .flick(.left)),
            ("scroll down", .swipe(.up)), ("scroll up", .swipe(.down)), ("اسحب للفيديو التالي", .flick(.up)), ("انزل تحت", .swipe(.up)),
        ]
        for (task, move) in moves {
            XCTAssertEqual(RepeatRequest.move(for: task), move, task)
        }
        for task in ["like the video and scroll", "take a photo", "refresh the page", "the video"] {
            XCTAssertNil(RepeatRequest.move(for: task), task)
        }
    }

    // MARK: Transcripts that start over

    func testWordsDroppedAfterAPauseAreKept() {
        var heard = RunningTranscript()
        for report in ["Open", "Open Instagram", "Open Instagram and go to", "the", "the story", "the story of Sam"] { heard.hear(report) }
        XCTAssertEqual(heard.text, "Open Instagram and go to the story of Sam")

        var short = RunningTranscript()
        short.hear("open")
        short.hear("Instagram", after: 1.2)
        XCTAssertEqual(short.text, "open Instagram")

        var whole = RunningTranscript()
        for report in ["open Maps and", "find", "", "open Maps and find coffee"] { whole.hear(report) }
        XCTAssertEqual(whole.text, "open Maps and find coffee")
    }

    func testARevisionReplacesWhatWasHeard() {
        var heard = RunningTranscript()
        for report in ["What's", "What's up", "WhatsApp", "WhatsApp and call Sam", "WhatsApp and call Samir"] { heard.hear(report) }
        XCTAssertEqual(heard.text, "WhatsApp and call Samir")
    }
}
