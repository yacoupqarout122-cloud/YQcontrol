// Modified for YQcontrol (2026): starts from a shortcut without opening the app.

import AppIntents
import RunnerClient
import SwiftUI

@main
struct StardiveApp: App {
    @StateObject private var session = SessionController.shared
    @AppStorage(Appearance.key) private var appearance = Appearance.light

    init() {
        if let title = UIFont(name: Font.YQWeight.bold.rawValue, size: 17) {
            UINavigationBar.appearance().titleTextAttributes = [.font: title]
        }
        #if DEBUG
        DebugServer.shared.start()
        if let examples = UserDefaults.standard.string(forKey: "examples") {
            SessionController.shared.showExamples(running: examples != "idle", looping: examples == "loop")
        }
        #endif
    }

    /// The page to begin with; other than Home only for pictures of the design in the simulator.
    private var firstPage: Page {
        #if DEBUG
        Page.allCases.first { "\($0)" == UserDefaults.standard.string(forKey: "page") } ?? .home
        #else
        .home
        #endif
    }

    @ViewBuilder private var firstScreen: some View {
        #if DEBUG
        switch UserDefaults.standard.string(forKey: "screen") {
        case "guide": NavigationStack { ShortcutGuide() }.tint(Theme.ink)
        case "key": NavigationStack { KeyEditor(provider: .openRouter, saved: .constant(false)) }.tint(Theme.ink)
        case "models": ActionModelPicker(catalog: session.actionCatalog)
        case "memory": NavigationStack { MemoryView() }.tint(Theme.ink)
        default: RootView(page: firstPage)
        }
        #else
        RootView(page: firstPage)
        #endif
    }

    var body: some Scene {
        WindowGroup {
            firstScreen
                .environmentObject(session)
                .environment(\.font, .yq(16))
                .preferredColorScheme(appearance.scheme)
                .onOpenURL { url in Task { await session.helperOpened(url) } }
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

/// Ends the session and turns iCTRL off, which removes iOS's "Automation Running" message.
struct TurnOffIntent: AppIntent {
    static var title: LocalizedStringResource = "Turn Off YQcontrol"
    static var description = IntentDescription("Stops YQcontrol and iCTRL, without opening the app.")
    static var supportedModes: IntentModes { .background }

    @MainActor
    func perform() async throws -> some IntentResult {
        let session = SessionController.shared
        await session.turnOffHelper()
        if session.helperIsRunning { throw ShortcutProblem(text: session.problem) }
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

/// Asks the helper on this phone whether it is there.
enum RunnerProbe {
    private static let client = RunnerClient(credentials: nil)

    static func isRunning() async -> Bool { await client.isRunning() }
}

/// The links between this app and iCTRL. iCTRL opens `callback`, with its status added, once it is ready.
enum HelperLink {
    static let open = URL(string: "ictrl://start?callback=yqcontrol://ready")!

    static func isReturn(_ url: URL) -> Bool { url.scheme == "yqcontrol" && url.host() == "ready" }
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
        AppShortcut(
            intent: TurnOffIntent(),
            phrases: ["Turn off \(.applicationName)", "Stop \(.applicationName)"],
            shortTitle: "Turn Off YQcontrol",
            systemImageName: "stop.circle"
        )
    }
}
