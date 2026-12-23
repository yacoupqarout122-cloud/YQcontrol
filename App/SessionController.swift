// Modified for YQcontrol (2026): starts from a shortcut, pauses a task while you speak, speaks its
// questions and answers, hears Arabic, and closes everything on request.

import ActionModels
import AgentLoop
import AVFoundation
import Combine
import Foundation
import RunnerClient
import SonioxSpeech
import StardiveProtocol
import UIKit

/// One voice session: microphone and speech in, actions on the phone, Dynamic Island out.
@MainActor
final class SessionController: ObservableObject {
    typealias Phase = StardiveActivityAttributes.Phase

    enum Failure: Error, CustomStringConvertible {
        case microphoneDenied
        case noModelKey
        case missingKey(String)
        case needsApp(String)

        var description: String {
            switch self {
            case .microphoneDenied: "Microphone access was denied."
            case .noModelKey: "Add an OpenRouter API key in Settings to start."
            case .needsApp(let reason): reason
            case .missingKey(let provider): "Missing \(provider) API key. Add it in Settings or choose another model."
            }
        }
    }

    static let shared = SessionController()

    let actionCatalog = ActionCatalog()
    @Published var actionChoice = ActionChoice(rawValue: UserDefaults.standard.string(forKey: "actionModel") ?? "") ?? .automatic {
        didSet { UserDefaults.standard.set(actionChoice.rawValue, forKey: "actionModel") }
    }
    @Published var voiceChoice = VoiceChoice(rawValue: UserDefaults.standard.string(forKey: "voiceModel") ?? "") ?? .automatic {
        didSet { UserDefaults.standard.set(voiceChoice.rawValue, forKey: "voiceModel") }
    }
    @Published var skipActionCountdowns = UserDefaults.standard.bool(forKey: "skipActionCountdowns") {
        didSet { UserDefaults.standard.set(skipActionCountdowns, forKey: "skipActionCountdowns") }
    }
    @Published private(set) var isStarting = false
    @Published private(set) var isStopping = false
    @Published private(set) var isRunning = false
    var canConfigure: Bool { !isRunning && !isStarting && !isStopping }
    @Published private(set) var phase: Phase = .listening
    @Published private(set) var label = "Idle"
    @Published private(set) var heard = ""
    @Published private(set) var utterances: [String] = []
    @Published private(set) var problem = ""
    /// Seconds left before a risky action; nil when none is about to happen.
    @Published private(set) var countdown: Int?
    /// When a wait or the pause between two rounds of a loop ends.
    @Published private(set) var until: Date?
    let loudness = Loudness()
    let history = History()
    /// What it learned from earlier tasks.
    let memory = ExperienceStore(file: ExperienceStore.defaultFile)
    /// The setting "Learn from my tasks".
    static let learnsKey = "learnsFromTasks"
    private var learns: Bool { UserDefaults.standard.object(forKey: Self.learnsKey) as? Bool ?? true }
    /// The setting "Free backup AI".
    static let freeBackupKey = "usesFreeBackup"

    /// Whether iCTRL is running, as of the last `refreshHelper()`.
    @Published private(set) var helperIsRunning = false

    /// The setting "Turn off iCTRL when I stop".
    static let turnsOffHelperKey = "turnsOffHelper"
    private var turnsOffHelper: Bool { UserDefaults.standard.object(forKey: Self.turnsOffHelperKey) as? Bool ?? true }
    /// What the user asked for when iCTRL had to be opened first: a typed command, or nil to talk.
    private var asked: (command: String?, at: Date)?

    private let mic = MicCapture()
    private var appleSpeech: SpeechPipeline?
    private var inputMonitor: AudioInputMonitor?
    private var speechTask: Task<Void, Never>?
    private var speechName = "off"
    private let island = IslandController()
    private var recognizer: (any SpeechRecognizing)?
    private var loop: AgentLoop?
    private var phone: RunnerClient?
    private var work: [Task<Void, Never>] = []
    private var meter: Timer?
    private var startup: Task<Void, Error>?
    private var startedAt: Date?
    private var modelName = ""
    private var model: (any ActionModel)?
    private var warmedAt = Date.distantPast
    /// False in a session started by typing: its microphone only keeps the app alive.
    @Published private(set) var listens = true
    private var startedInBackground = false
    /// Whether the microphone still has to be opened for the first time while another app is in front.
    private var opensMicBehindOthers = false
    private var lastTask: TaskMetrics?
    private var log = SessionLog()
    private let speaker = Speaker()
    /// Whether something was done since the last "Listening".
    private var hasWorked = false

    private init() {
        speaker.systemTurnsVoice = { [weak self] in self?.mic.isClear != true }
        NotificationCenter.default.addObserver(forName: .stardiveStopRequested, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in await self?.stop() }
        }
        NotificationCenter.default.addObserver(forName: .stardiveCancelRequested, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in await self?.loop?.cancelPendingConfirmation() }
        }
    }

    // MARK: - Lifecycle

    func settingsDidChange() {
        if canConfigure { problem = "" }
    }

    /// `listening: false` starts a test session: the microphone runs only to keep the app alive
    /// in the background, and nothing it picks up is recognised or sent anywhere.
    ///
    /// `inBackground`: started by a shortcut while another app is in front. iOS then allows the
    /// microphone only while a Live Activity shows, so the session doesn't start without one.
    func start(listening: Bool = true, inBackground: Bool = false) async {
        guard canConfigure else { return }
        isStarting = true
        listens = listening
        startedInBackground = inBackground
        opensMicBehindOthers = inBackground
        defer {
            startup = nil
            isStarting = false
        }
        problem = ""
        utterances = []
        lastTask = nil
        log.add("session started")
        phase = .thinking
        label = "Starting"
        heard = ""
        let startup = Task {
            let model = try makeModel()
            if listening { try prepareSpeech() }
            guard await AVAudioApplication.requestRecordPermission() else { throw Failure.microphoneDenied }
            try Task.checkCancellation()
            await island.start(.init(phase: .thinking, label: "Starting", heard: ""))
            if inBackground, !island.isShowing {
                throw Failure.needsApp("iOS didn't allow the Dynamic Island. Turn on Live Activities for YQcontrol in Settings. \(island.lastError)")
            }
            if inBackground { try await waitForHelper() }
            try Task.checkCancellation()
            let phone = try await connectRunner()
            try Task.checkCancellation()
            self.phone = phone
            self.model = model
            warmedAt = .distantPast
            keepWarm()
            var config = AgentLoopConfig()
            if skipActionCountdowns { config.confirmationSeconds = 0 }
            // Heard to the end first: half a sentence often means something else.
            config.startsWhileSpeaking = false
            config.pausesForSpeech = true
            config.pauseTimeout = 8
            config.maxActions = 60
            config.maxModelCalls = 30
            let loop = AgentLoop(phone: LoggedPhone(phone: phone, log: log), model: model, config: config, memory: learns ? memory : nil)
            self.loop = loop
            modelName = model.name
            learnAim()
            if listening {
                try await startListening(loop: loop)
            } else {
                try await openMic()
                log.add("typing only: speech is not recognised")
            }
            follow(loop)
        }
        self.startup = startup
        do {
            try await startup.value
            if startup.isCancelled { throw CancellationError() }
        } catch {
            if !startup.isCancelled { problem = describe(error) }
            await teardown()
            if startup.isCancelled, turnsOffHelper { _ = await storedRunner()?.stopServer() }
            await island.end()
            label = "Idle"
            return
        }

        isRunning = true
        monitorInput(listening: listening)
        startedAt = .now
        if !island.lastError.isEmpty { problem = island.lastError }
        meter = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isRunning else { return }
                let stats = self.mic.stats
                self.inputMonitor?.check(buffers: stats.buffers)
                if self.inputMonitor?.paused == false, self.loudness.level != stats.level {
                    self.loudness.level = stats.level
                }
            }
        }
    }

    /// Carries out a typed command. Without a running session it starts one that doesn't listen.
    /// False when it couldn't.
    func send(typed text: String) async -> Bool {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return false }
        guard isRunning else { return await begin(typed: text) }
        await inject(utterance: text)
        return true
    }

    /// Starts a session from the app's own screen: to talk, or to carry out `command`. When iCTRL
    /// isn't running it is opened first, and opens this app again once it is ready.
    @discardableResult
    func begin(typed command: String? = nil) async -> Bool {
        guard canConfigure else { return false }
        problem = ""
        guard await !RunnerProbe.isRunning() else { return await startHere(command) }
        asked = (command, .now)
        if await UIApplication.shared.open(HelperLink.open) { return true }
        asked = nil
        problem = "iCTRL couldn't be opened. Is iCTRLUITests-Runner still on this iPhone?"
        return false
    }

    /// iCTRL has started and opened this app again. A link nobody here asked for does nothing.
    func helperOpened(_ url: URL) async {
        guard let asked, HelperLink.isReturn(url), Date.now.timeIntervalSince(asked.at) < 120 else { return }
        self.asked = nil
        // Recording and the Dynamic Island can only start once the app is fully in front.
        for _ in 0..<30 where UIApplication.shared.applicationState != .active {
            try? await Task.sleep(for: .milliseconds(100))
        }
        guard await RunnerProbe.isRunning() else {
            problem = "iCTRL didn't start. Open iCTRLUITests-Runner yourself, then try again."
            return
        }
        _ = await startHere(asked.command)
    }

    private func startHere(_ command: String?) async -> Bool {
        await start(listening: command == nil)
        guard isRunning else { return false }
        if let command { await inject(utterance: command) }
        return true
    }

    /// Starts a session for a shortcut or Siri, without opening the app, and carries out
    /// `command` if one was typed. Throws what went wrong, in words Siri can read out.
    func startFromShortcut(typed command: String? = nil) async throws {
        for _ in 0..<80 where isStopping { try await Task.sleep(for: .milliseconds(100)) }
        if isStarting {
            guard command != nil else { return }
            throw Failure.needsApp("YQcontrol is still starting. Try again in a moment.")
        }
        if !isRunning { try await startBehindOtherApps(listening: command == nil) }
        if let command { await inject(utterance: command.trimmingCharacters(in: .whitespacesAndNewlines)) }
    }

    private func startBehindOtherApps(listening: Bool) async throws {
        guard AVAudioApplication.shared.recordPermission == .granted, SecretStore.get(.runner) != nil else {
            throw Failure.needsApp("Open YQcontrol and tap Talk once first, to allow the microphone and the helper.")
        }
        await start(listening: listening, inBackground: true)
        if !isRunning { throw Failure.needsApp(problem.isEmpty ? "YQcontrol couldn't start." : problem) }
    }

    /// Waits for iCTRL, which the shortcut has only just opened. A shortcut gets about 30 seconds.
    private func waitForHelper() async throws {
        if await RunnerProbe.isRunning() { return }
        show(.thinking, "Starting", heard: "Waiting for iCTRL.")
        let deadline = Date.now.addingTimeInterval(20)
        while Date.now < deadline {
            try await Task.sleep(for: .milliseconds(400))
            guard await RunnerProbe.isRunning() else { continue }
            // It answers a moment before it has moved to the background.
            try await Task.sleep(for: .seconds(1))
            return
        }
        throw Failure.needsApp("iCTRL didn't start. If it asked for your passcode, try again. If the iPhone was restarted, run Setup.cmd on the PC first.")
    }

    func refreshHelper() async { helperIsRunning = await RunnerProbe.isRunning() }

    /// Turns iCTRL off, after ending the session if there is one.
    func turnOffHelper() async {
        await stop()
        guard canConfigure else { return }
        isStopping = true
        defer { isStopping = false }
        problem = ""
        if await RunnerProbe.isRunning(), await storedRunner()?.stopServer() != true { reportHelperStillOn() }
        await refreshHelper()
    }

    private func reportHelperStillOn() {
        problem = "iCTRL is still on. Hold both volume buttons to turn it off."
    }

    /// Closes every app on the phone with iCTRL, this one and iCTRL itself last. It has to be last,
    /// because it is what does the closing. An iCTRL too old for it only ends the session.
    private func closeEverything() async {
        guard isRunning, !isStopping, let phone else { return }
        history.settled()
        let closes = (try? await phone.clearApps()) ?? false
        log.add("closing every app: \(closes)")
        await stop(leavingHelper: closes)
        if !closes { problem = "This iCTRL can’t close apps yet. Install the new one with the installer on the PC." }
    }

    /// `leavingHelper`: iCTRL is closing everything and then ends by itself.
    func stop(leavingHelper: Bool = false) async {
        if let startup {
            startup.cancel()
            await recognizer?.stop()
            return
        }
        guard isRunning else { return }
        isStopping = true
        let time = UIApplication.shared.beginBackgroundTask(withName: "Stopping")
        defer {
            isStopping = false
            UIApplication.shared.endBackgroundTask(time)
        }
        isRunning = false
        var helperIsOff = true
        if turnsOffHelper, !leavingHelper, let phone {
            // Before the microphone stops: without it, iOS would suspend the app halfway.
            inputMonitor?.stop()
            inputMonitor = nil
            await loop?.stop()
            show(.thinking, "Stopping", heard: "Turning off iCTRL.")
            helperIsOff = await phone.stopServer()
        }
        await teardown()
        loudness.level = 0
        label = "Idle"
        await island.end()
        if !helperIsOff { reportHelperStillOn() }
        if !leavingHelper { await refreshHelper() }
    }

    private func teardown() async {
        meter?.invalidate()
        meter = nil
        inputMonitor?.stop()
        inputMonitor = nil
        work.forEach { $0.cancel() }
        work = []
        let recognizer = detachInput()
        speechName = "off"
        let previous = loop
        loop = nil
        phone = nil
        model = nil
        countdown = nil
        until = nil
        speaker.stop()
        history.stopped()
        await previous?.stop()
        await recognizer?.stop()
    }

    private func detachInput(keepingSession: Bool = false) -> (any SpeechRecognizing)? {
        speechTask?.cancel()
        speechTask = nil
        mic.stop(keepingSession: keepingSession)
        appleSpeech?.stop()
        appleSpeech = nil
        let previous = recognizer
        recognizer = nil
        return previous
    }

    private func monitorInput(listening: Bool) {
        inputMonitor = AudioInputMonitor(engine: { [weak self] in self?.mic.engine }, pause: { [weak self] in
            guard let self, let loop = self.loop else { return }
            // Never join the start of a command from the old route to speech after the gap.
            let previous = self.detachInput(keepingSession: true)
            self.loudness.level = 0
            self.show(.thinking, "Mic paused", heard: "Waiting for microphone input.")
            Task {
                await loop.stop()
                await previous?.stop()
            }
        }, resume: { [weak self] in
            guard let self, self.isRunning, let loop = self.loop else { throw CancellationError() }
            self.opensMicBehindOthers = UIApplication.shared.applicationState != .active
            if listening {
                try self.prepareSpeech()
                try await self.startListening(loop: loop)
            } else {
                try await self.openMic()
            }
            self.show(.listening, listening ? "Listening" : "Ready", heard: "")
        }, fail: { [weak self] message in
            guard let self, let loop = self.loop else { return }
            self.problem = message
            Task { [weak self] in
                guard self?.loop === loop else { return }
                await self?.stop()
            }
        })
    }

    // MARK: - Parts

    /// The AIs a task may ask, in the order they are asked.
    func modelsInUse() -> [ChatCompletionsActionModel] {
        guard let key = SecretStore.get(.openrouter) else { return [] }
        let models = actionCatalog.actionModels(for: actionChoice, apiKey: key)
        return [models.primary, models.fallback, freeBackup(key: key)].compactMap { $0 }
    }

    /// Tests once, in the background, where a newly chosen AI taps. The next start makes use of it.
    private func learnAim() {
        guard let model = modelsInUse().first, model.configuration.model != "openrouter/free", AimTest.known(model.configuration.model) == nil else { return }
        let log = log
        Task.detached(priority: .background) {
            guard let result = try? await AimTest.run(model) else { return }
            AimTest.keep(result, for: model.configuration.model, writes: model.configuration.coordinates)
            await MainActor.run { log.add("aim of \(model.name): \(result)") }
        }
    }

    private func freeBackup(key: String) -> ChatCompletionsActionModel? {
        guard UserDefaults.standard.bool(forKey: Self.freeBackupKey), actionChoice != .model("openrouter/free") else { return nil }
        return .freeBackup(apiKey: key)
    }

    /// Automatic sends a request to a second model when the first fails; the free backup, when it is
    /// switched on, comes last.
    private func makeModel() throws -> any ActionModel {
        let log = log
        func logged(_ model: ChatCompletionsActionModel) -> LoggedActionModel {
            LoggedActionModel(model: model, log: log)
        }
        let primary: (any ActionModel)?
        var secondary: (any ActionModel)?
        if let openRouter = SecretStore.get(.openrouter) {
            let models = actionCatalog.actionModels(for: actionChoice, apiKey: openRouter)
            primary = RetryingActionModel(logged(models.primary))
            secondary = models.fallback.map(logged)
            if let free = freeBackup(key: openRouter).map(logged) {
                secondary = secondary.map { FallbackActionModel(primary: $0, secondary: free) } ?? free
            }
        } else {
            guard actionChoice == .automatic else { throw Failure.missingKey("OpenRouter") }
            primary = SecretStore.get(.cerebras).map { RetryingActionModel(logged(.inkling(apiKey: $0))) }
            secondary = SecretStore.get(.gmi).map { logged(.terra(apiKey: $0)) }
        }
        switch (primary, secondary) {
        case let (primary?, secondary?):
            // Automatic asks its second model early when the first is slow. The free backup is never asked early.
            let isPair = actionChoice == .automatic
            return InstantActionModel(FallbackActionModel(primary: primary, secondary: secondary, hedgeDelay: isPair ? 1.5 : nil))
        case let (model?, nil), let (nil, model?): return InstantActionModel(model)
        case (nil, nil): throw Failure.noModelKey
        }
    }

    /// The on-phone runner with the stored pairing; nil before the first one.
    private func storedRunner() -> RunnerClient? {
        guard let stored = SecretStore.get(.runner),
              let credentials = try? JSONDecoder().decode(RunnerCredentials.self, from: Data(stored.utf8)) else { return nil }
        return RunnerClient(credentials: credentials)
    }

    /// Uses the stored pairing with the on-phone runner, or asks the user to approve a new one.
    private func connectRunner() async throws -> RunnerClient {
        if let client = storedRunner() {
            do {
                _ = try await client.call("device_info")
                return client
            } catch RunnerError.unauthorized {
                // The runner no longer knows this key; pair again below.
                SecretStore.remove(.runner)
            }
        }
        show(.confirming, "Pairing", heard: "Allow the pairing request notification from the runner.")
        let client = RunnerClient(credentials: nil)
        let credentials = try await client.pair(clientName: "Stardive")
        SecretStore.set(String(decoding: try JSONEncoder().encode(credentials), as: UTF8.self), for: .runner)
        show(.thinking, "Starting", heard: "")
        return client
    }

    private func prepareSpeech() throws {
        let language = SpokenLanguage.current, patience = Patience.current.factor
        func openRouter(_ model: OpenRouterSpeechRecognizer.Model, key: String) {
            // A model told one language hears it better; for both, it tells them apart by itself.
            recognizer = OpenRouterSpeechRecognizer(apiKey: key, model: model, silence: 1.4 * patience,
                                                    language: language == .both ? nil : language.codes.first)
            speechName = model.rawValue
        }
        switch voiceChoice {
        case .automatic, .soniox:
            if let key = SecretStore.get(.soniox) {
                recognizer = SonioxSpeechRecognizer(apiKey: key, languageHints: language.codes, endpoint: .patient(patience))
                speechName = "soniox"
            } else if voiceChoice == .soniox {
                throw Failure.missingKey("Soniox")
            } else if language == .both, let key = SecretStore.get(.openrouter) {
                // Apple's recognizer hears one language at a time.
                openRouter(.transcribeMini, key: key)
            } else {
                speechName = "apple"
            }
        case .apple:
            speechName = "apple"
        case .openRouter(let model):
            guard let key = SecretStore.get(.openrouter) else { throw Failure.missingKey("OpenRouter") }
            openRouter(model, key: key)
        }
    }

    /// Opens the microphone. For a shortcut it first tries behind the app in front. When iOS
    /// refuses, iCTRL brings this app forward for the moment it takes, and then goes back.
    private func openMic(_ output: MicCapture.Output = .meterOnly) async throws {
        guard opensMicBehindOthers else { return try mic.start(output) }
        opensMicBehindOthers = false
        for request in MicCapture.Request.allCases {
            do {
                try mic.start(output, request: request)
                if await micDelivers() {
                    log.add("microphone opened in the background (\(request))")
                    return
                }
                log.add("microphone in the background (\(request)): silent")
            } catch {
                log.add("microphone in the background (\(request)): \((error as NSError).code)")
            }
            mic.stop()
            try Task.checkCancellation()
        }
        let previous = try await comeToFront()
        do {
            // Siri can hold the microphone for a moment after it has run the shortcut.
            for _ in 0..<10 {
                if (try? mic.start(output)) != nil { break }
                try await Task.sleep(for: .milliseconds(300))
            }
            try mic.start(output)
            guard await micDelivers() else { throw Failure.needsApp("The microphone is silent. Try again.") }
        } catch {
            await goBack(to: previous)
            throw error
        }
        log.add("microphone opened in front")
        await goBack(to: previous)
    }

    /// Whether sound arrives from the microphone that was just opened.
    private func micDelivers() async -> Bool {
        let before = mic.stats.buffers
        for _ in 0..<15 {
            try? await Task.sleep(for: .milliseconds(100))
            if mic.stats.buffers > before { return true }
        }
        return false
    }

    /// Has iCTRL open this app, like a tap on its icon. Returns the app that was in front before.
    private func comeToFront() async throws -> String? {
        let refused = Failure.needsApp("iOS didn't allow the microphone. Open YQcontrol and tap Talk.")
        guard let phone, let own = Bundle.main.bundleIdentifier else { throw refused }
        let info = try? await phone.call("device_info", timeout: 5)
        let previous = info?["system"]?["foreground_app"]?.stringValue
        _ = try await phone.call("activate_app", ["bundle_id": .string(own)], timeout: 10)
        for _ in 0..<50 {
            if UIApplication.shared.applicationState == .active { return previous }
            try await Task.sleep(for: .milliseconds(100))
        }
        throw refused
    }

    private func goBack(to app: String?) async {
        guard let phone else { return }
        if let app, app != Bundle.main.bundleIdentifier, app != "com.apple.springboard", !app.lowercased().contains("xctrunner"),
           (try? await phone.call("activate_app", ["bundle_id": .string(app)], timeout: 10)) != nil { return }
        _ = try? await phone.call("home", timeout: 10)
    }

    private func startListening(loop: AgentLoop) async throws {
        guard let recognizer else {
            if startedInBackground, SpeechPipeline.isUndecided {
                throw Failure.needsApp("Open YQcontrol and tap Talk once first, to allow speech recognition.")
            }
            try await SpeechPipeline.requestPermissions()
            try Task.checkCancellation()
            let appleSpeech = SpeechPipeline(locale: SpokenLanguage.current.appleLocale)
            self.appleSpeech = appleSpeech
            appleSpeech.onPartial = { [weak self, weak appleSpeech] text in
                Task { @MainActor in
                    guard let appleSpeech, self?.appleSpeech === appleSpeech else { return }
                    await self?.receive(.partial(text), from: loop)
                }
            }
            appleSpeech.onUtterance = { [weak self, weak appleSpeech] text in
                Task { @MainActor in
                    guard let appleSpeech, self?.appleSpeech === appleSpeech else { return }
                    await self?.receive(.utterance(text), from: loop)
                }
            }
            let gate = speaker.gate
            try await openMic(.native { buffer in if gate.isOpen { appleSpeech.append(buffer) } })
            try appleSpeech.start()
            return
        }
        try await recognizer.start(sampleRate: MicCapture.outputSampleRate)
        try Task.checkCancellation()
        speechTask = Task { [weak self] in
            for await event in recognizer.events {
                guard !Task.isCancelled else { break }
                await self?.receive(event, from: loop)
            }
        }
        let gate = speaker.gate
        try await openMic(.pcm16 { audio in if gate.isOpen { recognizer.append(pcm16: audio) } })
    }

    private func follow(_ loop: AgentLoop) {
        speaker.begin()
        work.append(Task { [weak self] in
            for await status in loop.statuses {
                guard !Task.isCancelled else { break }
                self?.apply(status)
            }
        })
        work.append(Task { [weak self] in
            for await _ in loop.requests {
                guard !Task.isCancelled else { break }
                // Ending the session cancels this task, so what it asked for runs in one of its own.
                Task { await self?.closeEverything() }
            }
        })
        work.append(Task { [weak self] in
            for await metrics in loop.metrics {
                guard !Task.isCancelled else { break }
                self?.lastTask = metrics
                self?.history.ended(metrics)
                let early = metrics.startedEarlyBy > 0
                    ? String(format: ", started %.2f s before the sentence ended (%d early calls)", metrics.startedEarlyBy, metrics.earlyModelCalls)
                    : ""
                self?.log.add("task \(metrics.outcome): \(metrics.actions) actions, \(metrics.modelCalls) model calls, \(String(format: "%.2f", metrics.totalTime)) s after the sentence\(early)")
            }
        })
    }

    // MARK: - Events

    /// Connects to the model ahead of the request that is probably coming. Servers drop a
    /// connection that has been quiet for a while, so this runs again when speech begins.
    private func keepWarm() {
        guard let model, Date.now.timeIntervalSince(warmedAt) > 40 else { return }
        warmedAt = .now
        Task { await model.warmUp() }
    }

    private func receive(_ event: SpeechEvent, from loop: AgentLoop) async {
        guard self.loop === loop, !isStopping else { return }
        let otherSound = AVAudioSession.sharedInstance().isOtherAudioPlaying
        switch event {
        case .partial(let text):
            guard await loop.takes(text, overOtherSound: otherSound) else { return }
            keepWarm()
            if phase == .listening, label != "Paused" { show(.listening, label == "Question" ? label : "Listening", heard: text) }
            await loop.handle(partial: text, overOtherSound: otherSound)
        case .utterance(let text):
            // What a video says while something is being done is no command.
            guard await loop.takes(text, overOtherSound: otherSound) else {
                await loop.handle(utterance: text, overOtherSound: otherSound)
                return
            }
            utterances.append(text)
            if !SpokenCommand.isRemark(text) { history.began(text, typed: false) }
            log.add("heard: \(text)")
            await loop.handle(utterance: text, overOtherSound: otherSound)
        case .failed(let reason):
            log.add("speech failed: \(reason)")
            problem = reason
            await stop()
        }
    }

    /// Sends text through the loop as if it had been spoken.
    func inject(utterance text: String) async {
        guard let loop, !text.isEmpty else { return }
        utterances.append(text)
        if !SpokenCommand.isRemark(text) { history.began(text, typed: true) }
        log.add("typed: \(text)")
        await loop.handle(utterance: text, isTyped: true)
    }

    /// Sends an unfinished transcript through the loop as if the user were still speaking. For tests.
    func inject(partial text: String) async {
        guard let loop, !text.isEmpty else { return }
        if phase == .listening { show(.listening, "Listening", heard: text) }
        await loop.handle(partial: text)
    }

    /// What the session sees on the phone right now: the numbered element list the model would
    /// get, and how long the read took. For tests.
    func look() async -> [String: Any] {
        guard let phone else { return ["error": "no session is running"] }
        let began = Date()
        do {
            let seen = try await phone.observe(includeImage: true)
            return [
                "took_ms": Int(Date().timeIntervalSince(began) * 1000),
                "app": seen.appBundleID,
                "size": [seen.width, seen.height],
                "image_bytes": seen.jpeg?.count ?? 0,
                "elements": seen.elements.map { "\($0.index) \($0.kind) \"\($0.label)\" at \(Int($0.x + $0.width / 2)),\(Int($0.y + $0.height / 2))" },
            ]
        } catch {
            return ["error": String(describing: error)]
        }
    }

    func cancelConfirmation() async {
        await loop?.cancelPendingConfirmation()
    }

    private func apply(_ status: AgentStatus) {
        guard inputMonitor?.paused != true, !isStopping else { return }
        let phase = Phase(rawValue: status.phase.rawValue) ?? .listening
        if status.label == "Stopped" || status.label == "Cancelled" { history.stopped() }
        if status.phase != .listening { hasWorked = true }
        if hasWorked, status.label == "Listening" {
            hasWorked = false
            history.settled()
        }
        if status.isForUser { speaker.say(status.detail) }
        followVideos(status)
        let detail = status.detail.isEmpty ? (utterances.last ?? "") : status.detail
        let label = !listens && status.label == "Listening" ? "Ready" : status.label
        show(phase, label, heard: detail, countdown: status.countdown.map { Int($0.rounded(.up)) }, until: status.until)
    }

    /// While a loop goes through videos, the recognizer that works in clips cuts them shorter.
    private func followVideos(_ status: AgentStatus) {
        guard let recognizer = recognizer as? OpenRouterSpeechRecognizer else { return }
        let loops = status.label == "Looping"
        guard loops || status.phase != .acting else { return }
        Task { await recognizer.setOverVideo(loops) }
    }

    private func show(_ phase: Phase, _ label: String, heard: String, countdown: Int? = nil, until: Date? = nil) {
        self.phase = phase
        self.label = label
        self.heard = heard
        self.countdown = countdown
        self.until = until
        island.set(.init(phase: phase, label: label, heard: heard, countdown: countdown, until: until))
    }

    func dismissProblem() { problem = "" }

    private func describe(_ error: Error) -> String {
        if (error as NSError).domain == NSOSStatusErrorDomain {
            return "iOS refused the microphone (\((error as NSError).code)). Open YQcontrol and tap Talk."
        }
        return (error as? LocalizedError)?.errorDescription ?? "\(error)"
    }

    // MARK: - Status

    var recentTaps: [String] { log.recentTaps }

    func clearTaps() { log.clearTaps() }

    /// A snapshot for the debug server and for tests.
    func status() -> [String: Any] {
        let audio = mic.stats
        var result: [String: Any] = [
            "running": isRunning,
            "phase": phase.rawValue,
            "label": label,
            "heard": heard,
            "utterances": utterances,
            "problem": problem,
            "audio_buffers": audio.buffers,
            "audio_level": audio.level,
            "model": modelName,
            "speech": speechName,
            "island_showing": island.isShowing,
            "island_updates": island.updatesSent,
            "island_error": island.lastError,
            "uptime_s": startedAt.map { Date.now.timeIntervalSince($0) } ?? 0,
            "app_state": AppState.current,
            "secrets": SecretStore.present,
            "log": log.recent,
        ]
        if let task = lastTask {
            result["last_task"] = [
                "instruction": task.instruction,
                "outcome": "\(task.outcome)",
                "first_action_emitted_s": task.firstActionEmittedAfter ?? -1,
                "first_action_performed_s": task.firstActionPerformedAfter ?? -1,
                "model_calls": task.modelCalls,
                "early_model_calls": task.earlyModelCalls,
                "started_early_by_s": task.startedEarlyBy,
                "actions": task.actions,
                "total_s": task.totalTime,
                "model_first_action_ms": task.modelTimings.map(\.firstActionMs),
                "model_first_token_ms": task.modelTimings.map(\.firstTokenMs),
            ] as [String: Any]
        }
        return result
    }

    #if DEBUG
    /// Fills the screens with examples, for pictures of the design in the simulator.
    func showExamples(running: Bool, looping: Bool = false) {
        let now = Date.now
        func entry(_ text: String, _ minutes: Double, _ state: History.Entry.State, actions: Int = 0, seconds: Double = 0, note: String = "") -> History.Entry {
            History.Entry(text: text, at: now.addingTimeInterval(-minutes * 60), state: state, actions: actions, seconds: seconds, note: note)
        }
        history.fill(with: [
            entry("Open Maps and find coffee near me", 2, running ? .running : .done, actions: 4, seconds: 5.8),
            entry("Set a timer for ten minutes", 14, .done, actions: 3, seconds: 3.1),
            entry("Search YouTube for Arabic coffee recipes", 21, .changed),
            entry("Turn on dark mode in Settings", 22, .done, actions: 5, seconds: 7.4),
            entry("Text Sam that I'm on my way", 40, .stopped),
            entry("Open my last photo", 55, .failed, note: "Couldn't find that button on the screen."),
        ])
        helperIsRunning = true
        problem = UserDefaults.standard.string(forKey: "problem") ?? ""
        guard running else { return }
        isRunning = true
        if looping {
            show(.acting, "Looping", heard: "Scroll to the next video \u{00B7} 12 done", until: now.addingTimeInterval(14))
        } else {
            show(.acting, "Tapping", heard: "Open Maps and find coffee near me")
        }
        loudness.level = 0.55
        Task {
            try? await Task.sleep(for: .seconds(1))
            await island.start(.init(phase: .acting, label: label, heard: heard, until: until))
        }
    }
    #endif
}
