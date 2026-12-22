// Added for YQcontrol (2026).

import Foundation
import StardiveProtocol

/// Answers "open Camera" and the like at once, without asking a model; everything else goes to `model`.
///
/// Only a sentence that is nothing but the request to open one of the apps named here counts. When
/// the screen in front has a control of that name, as with "open settings" inside another app, the
/// model decides which was meant. The agent loop treats the answer like any other: while the user
/// is still speaking it waits where the name could go on, and asks again when the sentence does.
public struct InstantActionModel: ActionModel {
    public let model: any ActionModel

    public var name: String { model.name }

    public init(_ model: any ActionModel) {
        self.model = model
    }

    public func warmUp() async { await model.warmUp() }

    public func actions(for request: ModelRequest) -> AsyncThrowingStream<ModelEvent, Error> {
        guard let app = Self.app(in: request) else { return model.actions(for: request) }
        return AsyncThrowingStream { output in
            if request.history.last?.action != .open(app: app) { output.yield(.action(.open(app: app))) }
            output.yield(.action(.done(summary: "Opened \(app)")))
            output.yield(.finished(ModelTiming(firstTokenMs: 0, firstActionMs: 0, totalMs: 0)))
            output.finish()
        }
    }

    static func app(in request: ModelRequest) -> String? {
        // "Open Instagram" in the middle of a task is a part of it: the rest is still to be done.
        guard !request.continuesTask else { return nil }
        // Later lines correct earlier ones, so a complete request on the last line stands by itself.
        guard let line = request.instruction.split(separator: "\n").last, let app = app(named: String(line)) else { return nil }
        let screen = request.observation
        guard screen.appBundleID != "com.apple.springboard" else { return app }
        let isOnScreen = screen.elements.contains { $0.label.caseInsensitiveCompare(app) == .orderedSame }
        return isOnScreen ? nil : app
    }

    /// The app a sentence asks to open when it asks for nothing else.
    public static func app(named sentence: String) -> String? {
        let fillers: Set<String> = ["please", "ok", "okay", "now", "just", "um", "uh", "hey", "the", "my", "up",
                                    "لي", "تطبيق", "برنامج", "طيب", "يلا", "ممكن", "رجاء"]
        var words = SpokenText.words(sentence).filter { !fillers.contains($0) }
        if words.count > 2, ["can", "could", "would"].contains(words[0]), words[1] == "you" { words.removeFirst(2) }
        guard let verb = words.first, ["open", "launch", "افتح", "افتحي", "افتحلي"].contains(verb) else { return nil }
        words.removeFirst()
        if let app = apps[words.joined()] { return app }
        guard words.count > 1, let last = words.last, ["app", "application"].contains(last) else { return nil }
        return apps[words.dropLast().joined()]
    }

    /// Names as iOS shows them, by how they sound with the spaces taken out.
    private static let apps: [String: String] = {
        var apps: [String: String] = [:]
        for name in [
            "App Store", "Books", "Calculator", "Calendar", "Camera", "Clock", "Compass", "Contacts", "FaceTime", "Files",
            "Find My", "Fitness", "Freeform", "Health", "Home", "Journal", "Magnifier", "Mail", "Maps", "Measure", "Messages",
            "Music", "News", "Notes", "Passwords", "Phone", "Photos", "Podcasts", "Reminders", "Safari", "Settings",
            "Shortcuts", "Stocks", "Tips", "Translate", "Voice Memos", "Wallet", "Watch", "Weather",
            "Amazon", "Chrome", "ChatGPT", "Claude", "Discord", "Facebook", "Gmail", "Google", "Google Maps", "Instagram",
            "LinkedIn", "Messenger", "Netflix", "Pinterest", "Reddit", "SHEIN", "Snapchat", "Spotify", "Telegram", "Threads",
            "TikTok", "Twitch", "Uber", "WhatsApp", "YouTube", "Zoom",
        ] {
            apps[name.lowercased().filter { !$0.isWhitespace }] = name
        }
        for (spoken, name) in arabicNames {
            apps[spoken] = name
            apps["ال" + spoken] = name
        }
        // "Open home" is the Home Screen to most people.
        apps["home"] = nil
        return apps
    }()

    /// How the names sound in Arabic, spelled as `SpokenText` folds them, without spaces.
    private static let arabicNames: [String: String] = [
        "كاميرا": "Camera", "كامره": "Camera", "كاميره": "Camera", "صور": "Photos", "اعدادات": "Settings", "ضبط": "Settings",
        "خرائط": "Maps", "ملاحظات": "Notes", "تقويم": "Calendar", "ساعه": "Clock", "حاسبه": "Calculator", "رسائل": "Messages",
        "رسايل": "Messages", "طقس": "Weather", "بريد": "Mail", "هاتف": "Phone", "تلفون": "Phone", "متجر": "App Store",
        "مترجم": "Translate", "محفظه": "Wallet", "سفاري": "Safari", "ابستور": "App Store",
        "واتساب": "WhatsApp", "واتسب": "WhatsApp", "واتس": "WhatsApp", "وتساب": "WhatsApp", "وتس": "WhatsApp",
        "انستغرام": "Instagram", "انستجرام": "Instagram", "انستقرام": "Instagram", "انستا": "Instagram",
        "تيكتوك": "TikTok", "سناب": "Snapchat", "سنابشات": "Snapchat", "يوتيوب": "YouTube",
        "فيسبوك": "Facebook", "فيس": "Facebook", "ماسنجر": "Messenger", "تلغرام": "Telegram", "تليجرام": "Telegram",
        "تيليجرام": "Telegram", "تلجرام": "Telegram", "تيليغرام": "Telegram", "نتفلكس": "Netflix", "سبوتيفاي": "Spotify",
        "جوجل": "Google", "قوقل": "Google", "غوغل": "Google", "جوجلماب": "Google Maps", "كروم": "Chrome", "جيميل": "Gmail",
        "ديسكورد": "Discord", "زوم": "Zoom", "شيان": "SHEIN",
    ]
}
