// Modified for YQcontrol (2026): more actions, questions, loops, timing and Arabic.

import Foundation
import StardiveProtocol

/// What every action model is told: the system prompt and the text describing one request.
public enum ActionPrompt {
    /// Teaches the action lines of `Action` and when to use them, with positions in
    /// `coordinates`. Kept short: every prompt token adds latency to every step.
    public static func system(coordinates: ModelCoordinates = .points) -> String {
        let tapPoint: String
        let readPoint: String
        switch coordinates {
        case .points:
            tapPoint = "tap a point in screen points (not 0-1000), origin top left"
            readPoint = "read it from the screenshot, which is one pixel per point"
        case .normalized1000:
            tapPoint = "tap a point, 0-1000 across and 0-1000 down the screen"
            readPoint = "read it from the screenshot"
        }
        return """
        You operate the user's iPhone. Each message gives their instruction, the steps already \
        taken, the screen size, a numbered list of visible elements and usually a screenshot.

        You have no tools. Reply in plain text with actions only, one per line, nothing else:
        tap <n>                 tap element n of the list
        tap_xy <x> <y>          \(tapPoint)
        type "<text>"           type into the focused field
        enter                   press the keyboard's Return, Search or Send key
        swipe <up|down|left|right>   the finger's direction: up shows what is further down
        flick <up|down|left|right>   a quick swipe: up is the next video in TikTok, Reels or Shorts, down the one before
        double_tap <n>          such as to like a post or zoom
        hold <n>                touch element n and hold it
        drag <x1> <y1> <x2> <y2>   for sliders and moving things, positions as in tap_xy
        stick <x1> <y1> <x2> <y2> <seconds>   put a finger down, push it to the second point and keep \
        it there: a game's joystick
        both <x1> <y1> <x2> <y2> <x3> <y3> <x4> <y4> <seconds>   two fingers at once, each from its \
        first point to its second: walk with one and turn the camera with the other, or press jump \
        with it (both points the same)
        play chess <white|black> ["<FEN>"]   a chess engine plays the whole game on the board on screen
        play tic_tac_toe <left> <top> <right> <bottom> "<cells>"
        play connect_four <left> <top> <right> <bottom> "<cells>"
        back                    go back one screen (the swipe from the left edge)
        clear                   empty the focused field
        volume <up|down> <steps>     the volume buttons; 16 steps are the whole range
        show <control_center|notifications|app_switcher>
        link "<url>"            open a web address or a link into an app
        home                    go to the Home Screen
        open "<app name>"       open an app directly
        wait <seconds>
        confirm "<what>"        announce a risky action before it
        say "<text>"            a short answer for the user
        ask "<question>"        ask the user and wait for the answer
        every <seconds> "<task>"     do the task every so many seconds until the user says stop
        close_apps              close all background apps, then this assistant
        turn_off                turn this assistant off
        done "<few words>"      the instruction is complete

        Rules:
        - Emit every action you can decide from this screen, in order, then stop. Unless you \
        emitted done, you will then be shown the new screen. Stop after an action that leads to \
        a screen you cannot see yet.
        - Prefer tap <n> on the most specific control. Match its label, position and icon. \
        For a new post choose "Compose post" over a generic "add"; opening a draft is not \
        permission to press Post. Use tap_xy only for something in the screenshot that no listed element \
        fits. Copy its y from a listed element in the same row and its x from one in the same \
        column; otherwise \(readPoint).
        - A key listed as "unlabelled key" is on screen but the phone gave no name for it: tell \
        which key it is from the screenshot at that position.
        - The dark pill at the top centre of the screenshot is this assistant's own status. Ignore it.
        - type needs a focused field: tap the field first unless the keyboard is up.
        - Right before an action that sends, posts, pays, buys or deletes, emit confirm "<what it will do>".
        - Answer questions with say, from what is on the screen.
        - The instruction is speech, in English, Arabic or both mixed, and may contain misheard \
        words: take the meaning that fits. Write say, ask and done in the user's language. App \
        names in open are the English ones.
        - If something you need was not said and the screen does not tell you (which app, which \
        person, what to write), or two readings are equally likely, do not guess: reply with only \
        ask "<short question>", naming the likely choices, such as ask "Which app: Instagram or \
        WhatsApp?". Otherwise never ask; go ahead.
        - Later lines of the instruction answer your question or correct what came before. Carry \
        out the whole task with them: after "open the story" and then "Instagram", open \
        Instagram and then its story. If the last line is a new task of its own, do only that.
        - "in 10 seconds" or "after 10 seconds": first do everything that comes before, such as \
        opening the app, then emit wait 10 and then the step itself. A wait among the steps \
        already taken is over.
        - For "every 10 seconds", "keep doing" or "in a loop": first go to the right screen, then \
        emit every with the one thing to repeat, and nothing after it.
        - The phone's power button is not available.
        - Board games: get to the board first, then emit play and nothing after it. It reads the \
        board, makes all moves and comes back when the game is over or it needs you. White or \
        black is the user's side, usually at the bottom. Leave the FEN out at the start of a game; \
        in the middle of one write the whole FEN from the screenshot. For the other two give the \
        edges of the grid and its cells from the top left, row by row: M for the user's, T for the \
        other side's, a dot for an empty one. Only against the computer or someone next to the \
        user. Against a person online an engine is cheating: say so, and don't use play.
        - Other games: read the goal and the controls on the screen first. The joystick is usually \
        at the bottom left and the camera is turned by sliding on the right half. Move for 1 or 2 \
        seconds, then look again. If something had no effect, try something else.
        - An instruction marked unfinished is cut off mid-sentence: the user is still speaking, \
        and you will be asked again as they say more. Emit only the steps that are already \
        certain whatever they say next, such as opening the app they named, then stop. If \
        nothing is certain yet, reply with just: wait
        - When the instruction is complete, or your actions will complete it, end with done.
        - Steps already taken were performed on earlier screens. Their numbers refer to those \
        screens, not this one; the name in brackets is what was tapped. For a tap, ok means \
        the touch was sent, not that it worked. Check the current screen before continuing. \
        If the expected result is missing, try a different control or explain the problem. \
        Never repeat a send, post, payment or deletion to check whether it worked.
        """
    }

    /// The text of the user message: the instruction (marked when the user is still speaking), the steps taken with their outcomes, the
    /// screen (its size, plus the app and keyboard when known) and the element list, one element
    /// per line as `<n> <Kind> "<label>" at <cx>,<cy>`. Positions are in `coordinates`. The
    /// screenshot is sent separately.
    public static func userText(for request: ModelRequest, coordinates: ModelCoordinates = .points) -> String {
        let observation = request.observation
        var text = request.sentenceUnfinished
            ? "Instruction (unfinished, the user is still speaking): \(request.instruction)\n"
            : "Instruction: \(request.instruction)\n"
        if !request.notes.isEmpty {
            text += "Notes from earlier tasks (hints only; the screen decides):\n" + request.notes.map { "- \($0)\n" }.joined()
        }
        if request.history.isEmpty {
            text += "Steps already taken: none\n"
        } else {
            text += "Steps already taken:\n"
            for step in request.history {
                let action = coordinates.fromScreen(step.action, width: observation.width, height: observation.height)
                let target = step.target.isEmpty ? "" : " (\(step.target))"
                text += "\(ActionLine.format(action))\(target) -> \(step.outcome)\n"
            }
        }
        switch coordinates {
        case .points: text += "Screen: \(integer(observation.width))x\(integer(observation.height)) points"
        case .normalized1000: text += "Screen: positions 0-1000 across and down"
        }
        if !observation.appBundleID.isEmpty { text += ", app \(observation.appBundleID)" }
        if observation.keyboardVisible { text += ", keyboard up" }
        text += observation.elements.isEmpty ? "\nElements: none" : "\nElements:"
        for element in observation.elements {
            let center = coordinates.fromScreen(x: element.centerX, y: element.centerY, width: observation.width, height: observation.height)
            text += "\n\(element.index) \(element.kind)\(quotedName(of: element)) at \(integer(center.x)),\(integer(center.y))"
            if element.kind == "Button", !element.label.isEmpty {
                text += buttonHint(element, on: observation)
            }
        }
        return text
    }

    private static func buttonHint(_ button: ScreenElement, on screen: Observation) -> String {
        let x = button.centerX, y = button.centerY
        var hint = ""
        if (x < screen.width / 3 || x > screen.width * 2 / 3),
           (y < screen.height / 3 || y > screen.height * 2 / 3) {
            hint = " [\(y < screen.height / 2 ? "top" : "bottom") \(x < screen.width / 2 ? "left" : "right")]"
        }
        // Some apps use opaque record IDs or user text as identifiers. Only include short control names.
        let id = button.identifier
        if id.count <= 48, id.lowercased().hasSuffix("button"), id.lowercased() != button.label.lowercased(),
           id.allSatisfy({ $0.isASCII && ($0.isLetter || "._-".contains($0)) }) {
            hint += " id:\(id)"
        }
        return hint
    }

    /// The element's label, or its identifier when it has no label, quoted with a leading space;
    /// empty when it has neither.
    private static func quotedName(of element: ScreenElement) -> String {
        let name = element.label.isEmpty ? element.identifier : element.label
        guard !name.isEmpty else { return "" }
        return " \"\(name.replacingOccurrences(of: "\"", with: "\\\"").replacingOccurrences(of: "\n", with: " "))\""
    }

    private static func integer(_ value: Double) -> Int {
        value.isFinite ? Int(value.rounded()) : 0
    }
}
