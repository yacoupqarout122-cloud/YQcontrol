// Modified for YQcontrol (2026): starts from a shortcut without opening the app.

import AppIntents
import SwiftUI

@main
struct StardiveApp: App {
    @StateObject private var session = SessionController.shared

    init() {
        #if DEBUG
        DebugServer.shared.start()
        #endif
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(session)
                .preferredColorScheme(.dark)
        }
    }
}

/// Starts a session from the Action Button, Shortcuts or Siri without opening the app. An
/// `AudioRecordingIntent` may begin recording while another app is in front, as long as a Live
/// Activity shows, and a `LiveActivityIntent` may start that activity; both run in this app's process.
struct StartSessionIntent: AudioRecordingIntent, LiveActivityIntent {
    static var title: LocalizedStringResource = "Start YQcontrol"
    static var description = IntentDescription("Start listening in the Dynamic Island, without opening the app.")
    static var supportedModes: IntentModes { .background }
    // Not from a locked phone: whoever holds it could otherwise start controlling it.
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }

    @MainActor
    func perform() async throws -> some IntentResult {
        do {
            try await SessionController.shared.startFromShortcut()
        } catch {
            throw ShortcutProblem(text: "\(error)")
        }
        return .result()
    }
}

/// Asks for a typed command on top of whatever app is in front, and carries it out.
struct TypeCommandIntent: AudioRecordingIntent, LiveActivityIntent {
    static var title: LocalizedStringResource = "Type to YQcontrol"
    static var description = IntentDescription("Type what you want done, without opening the app or speaking.")
    static var supportedModes: IntentModes { .background }
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }

    @Parameter(title: "Command", requestValueDialog: "What should I do?")
    var command: String

    @MainActor
    func perform() async throws -> some IntentResult {
        do {
            try await SessionController.shared.startFromShortcut(typed: command)
        } catch {
            throw ShortcutProblem(text: "\(error)")
        }
        return .result()
    }
}

/// Lets a shortcut open the helper only when it needs to.
struct HelperIsRunningIntent: AppIntent {
    static var title: LocalizedStringResource = "Is the Helper Running"
    static var description = IntentDescription("Whether iCTRLUITests-Runner is running, so a shortcut can open it if not.")
    static var supportedModes: IntentModes { .background }

    func perform() async throws -> some IntentResult & ReturnsValue<Bool> {
        .result(value: await RunnerProbe.isRunning())
    }
}

/// An error Shortcuts shows and Siri reads out as it is.
struct ShortcutProblem: Error, CustomLocalizedStringResourceConvertible {
    let text: String
    var localizedStringResource: LocalizedStringResource { "\(text)" }
}

/// Asks the helper on this phone whether it is there. `/whoami` needs no pairing.
enum RunnerProbe {
    static func isRunning() async -> Bool {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.connectionProxyDictionary = [:]
        configuration.timeoutIntervalForRequest = 3
        guard let url = URL(string: "http://127.0.0.1:8200/whoami"),
              let (_, response) = try? await URLSession(configuration: configuration).data(from: url) else { return false }
        return (response as? HTTPURLResponse)?.statusCode == 200
    }
}

struct StardiveShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: StartSessionIntent(),
            phrases: ["Start \(.applicationName)", "Run \(.applicationName)"],
            shortTitle: "Start YQcontrol",
            systemImageName: "waveform"
        )
        AppShortcut(
            intent: TypeCommandIntent(),
            phrases: ["Type to \(.applicationName)"],
            shortTitle: "Type to YQcontrol",
            systemImageName: "keyboard"
        )
    }
}
