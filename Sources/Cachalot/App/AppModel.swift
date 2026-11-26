import AppKit
import AVFAudio
import CachalotCore
import CachalotKit
import SwiftUI

/// Wires the pure `Conversation` state machine to audio, speech, the voice server and Orca.
@MainActor
final class AppModel: ObservableObject {
    // MARK: Settings
    @AppStorage("environmentID") var environmentID = ""
    @AppStorage("voiceURL") var voiceURL = "" { didSet { if oldValue != voiceURL { connectVoice() } } }
    @AppStorage("botName") var botName = ""
    @AppStorage("chatTitle") var chatTitle = ""
    @AppStorage("localeID") var localeID = "es-ES"
    @AppStorage("bargeIn") var bargeInEnabled = true
    @AppStorage("hotkey") private var hotkeyData = Data()
    @AppStorage("voiceProvider") var voiceProviderRaw = VoiceProviderKind.server.rawValue
    @AppStorage("appleVoice") var appleVoice = ""
    @AppStorage("elevenLabsVoice") var elevenLabsVoice = ""
    @AppStorage("openAIVoice") var openAIVoice = "coral"

    // MARK: UI state
    @Published private(set) var conversation = Conversation()
    @Published private(set) var environments: [Orca.Environment] = []
    @Published private(set) var bots: [Orca.Bot] = []
    @Published private(set) var status: String?
    @Published private(set) var liveTranscript = ""
    @Published private(set) var micLevel: Float = -160
    @Published var loginItemEnabled = LoginItem.isEnabled

    var hotkey: Hotkey {
        get { (try? JSONDecoder().decode(Hotkey.self, from: hotkeyData)) ?? .defaultValue }
        set {
            hotkeyData = (try? JSONEncoder().encode(newValue)) ?? Data()
            HotkeyCenter.shared.register(newValue)
            objectWillChange.send()
        }
    }

    // MARK: Parts
    private let audio = AudioIO()
    private lazy var player = ReplyPlayer(audio: audio)
    private let stream = VoiceStream()
    private let transcriber = Transcriber()
    private let mic = MicPipeline()
    private let sender = OrcaChatSender()
    private let cli = OrcaCLI.locate()
    private var watcher: ReplyWatcher?
    @Published private(set) var remoteVoices: [VoiceOption] = []

    private var endpointer: Endpointer?
    private var bargeInDetector: Endpointer?
    private var listening = false
    private var speechReady = false
    /// Speech operations (begin, finish, cancel) run strictly in order.
    private var speechChain: Task<Void, Never>?

    init() {
        let log: (String) -> Void = { Log.write($0) }
        audio.log = log; player.log = log; stream.log = log; transcriber.log = log; sender.log = log

        player.onStarted = { [weak self] in self?.dispatch(.playbackStarted) }
        player.onDrained = { [weak self] complete in
            self?.dispatch(.playbackDrained(replyComplete: complete))
            self?.updateMic()
        }
        stream.onSignal = { [weak self] in self?.voiceSignal($0) }
        mic.onLevel = { [weak self] level, t in
            MainActor.assumeIsolated { self?.micLevel(level, at: t) }
        }
        transcriber.onText = { [weak self] text in
            guard let self, self.listening else { return }
            self.liveTranscript = text
            self.endpointer?.noteTranscriptActivity(at: Self.now)
        }

        if let cli {
            let w = ReplyWatcher(player: player) { [weak self] chatID in
                try await cli.json(["agent", "read", "orca_session_id:\(chatID)",
                                    "--environment", self?.environmentID ?? "", "--limit", "30"],
                                   as: Orca.Transcript.self, timeout: 10)
            }
            w.log = log
            w.onError = { [weak self] in self?.report("Voice: \($0)") }
            watcher = w
        }

        HotkeyCenter.shared.onPress = { [weak self] in self?.dispatch(.hotkeyDown) }
        HotkeyCenter.shared.onRelease = { [weak self] in self?.dispatch(.hotkeyUp) }
        HotkeyCenter.shared.register(hotkey)

        if UserDefaults.standard.bool(forKey: "muted") { setMuted(true) }
        installDebugHooks()
        updateContextualStrings()
        Log.write("Cachalot started")
        Task { await bootstrap() }
    }

    static var now: TimeInterval { AVAudioTime.seconds(forHostTime: mach_absolute_time()) }

    var muted: Bool { conversation.muted }
    var conversationMode: Bool { conversation.conversationMode }
    var currentEnvironment: Orca.Environment? { environments.first { $0.id == environmentID } }

    func setMuted(_ on: Bool) {
        UserDefaults.standard.set(on, forKey: "muted")
        player.muted = on
        if on { watcher?.cancelSpeech() }
        dispatch(.setMuted(on))
    }

    func setConversationMode(_ on: Bool) {
        dispatch(.setConversationMode(on))
        updateMic()
    }

    func setLoginItem(_ on: Bool) {
        do { try LoginItem.set(on) } catch { report("Login item: \(error.localizedDescription)") }
        loginItemEnabled = LoginItem.isEnabled
    }

    func selectEnvironment(_ id: String) {
        environmentID = id
        if let env = currentEnvironment, let url = Orca.defaultVoiceURL(for: env) { voiceURL = url.absoluteString }
        Task { await loadBots() }
    }

    func selectBot(_ name: String) {
        botName = name
        updateContextualStrings()
        if voiceProvider != .server { connectVoice() }
    }

    // MARK: Startup

    private func bootstrap() async {
        // The saved voice server and speech model don't depend on the (slow) Orca CLI.
        let early = voiceProvider == .server ? !voiceURL.isEmpty : !(environmentID.isEmpty || botName.isEmpty)
        if early { connectVoice() }
        async let speech: Void = prepareSpeech()
        await loadEnvironments()
        if !early { connectVoice() }
        await loadRemoteVoices()
        await speech
    }

    func loadEnvironments() async {
        guard let cli else { report("Orca CLI not found. Install Orca."); return }
        do {
            environments = try await cli.json(["environment", "list"], as: Orca.Environments.self).environments
            if currentEnvironment == nil, let first = environments.first {
                environmentID = first.id
            }
            if voiceURL.isEmpty, let env = currentEnvironment, let url = Orca.defaultVoiceURL(for: env) {
                voiceURL = url.absoluteString
            }
            await loadBots()
        } catch {
            report("Orca: \(error.localizedDescription)")
        }
    }

    func loadBots() async {
        guard let cli, !environmentID.isEmpty else { return }
        do {
            bots = try await cli.json(["bot", "list", "--environment", environmentID], as: Orca.Bots.self).bots
            if !bots.contains(where: { $0.name == botName }), let first = bots.first { botName = first.name }
            updateContextualStrings()
        } catch {
            report("Orca bots: \(error.localizedDescription)")
        }
    }

    private func updateContextualStrings() {
        // Agent names are unusual words; telling the recognizer about them avoids "Gordi".
        transcriber.contextualStrings = Array(Set(bots.map(\.name) + ["Orca", "Coordi", botName])).filter { !$0.isEmpty }
    }

    func prepareSpeech() async {
        do {
            try await transcriber.prepare(localeID: localeID) { [weak self] msg in
                Task { @MainActor in self?.status = msg }
            }
            mic.setTargetFormat(transcriber.analyzerFormat)
            speechReady = true
            if status?.hasPrefix("Speech") == true { status = nil }
        } catch {
            speechReady = false
            report("Speech: \(error.localizedDescription)")
        }
    }

    var voiceProvider: VoiceProviderKind {
        get { VoiceProviderKind(rawValue: voiceProviderRaw) ?? .server }
        set { voiceProviderRaw = newValue.rawValue; objectWillChange.send(); connectVoice() }
    }

    func apiKey(for provider: VoiceProviderKind) -> String { Keychain.get(provider.rawValue) ?? "" }

    func setAPIKey(_ key: String, for provider: VoiceProviderKind) {
        Keychain.set(key.trimmingCharacters(in: .whitespacesAndNewlines), for: provider.rawValue)
        connectVoice()
        Task { await loadRemoteVoices() }
    }

    /// Voices offered for the current provider.
    var voiceOptions: [VoiceOption] {
        switch voiceProvider {
        case .server: []
        case .apple: AppleSynthesizer.voices(language: localeID)
        case .openAI: OpenAISynthesizer.voices
        case .elevenLabs: remoteVoices
        }
    }

    var selectedVoice: String {
        get {
            switch voiceProvider {
            case .server: ""
            case .apple: appleVoice
            case .elevenLabs: elevenLabsVoice
            case .openAI: openAIVoice
            }
        }
        set {
            switch voiceProvider {
            case .server: break
            case .apple: appleVoice = newValue
            case .elevenLabs: elevenLabsVoice = newValue
            case .openAI: openAIVoice = newValue
            }
            objectWillChange.send()
            watcher?.synthesizer = makeSynthesizer()
        }
    }

    func loadRemoteVoices() async {
        guard voiceProvider == .elevenLabs, !apiKey(for: .elevenLabs).isEmpty else { remoteVoices = []; return }
        do { remoteVoices = try await ElevenLabsSynthesizer.voices(apiKey: apiKey(for: .elevenLabs)) }
        catch { report("ElevenLabs: \(error.localizedDescription)") }
    }

    private func makeSynthesizer() -> (any Synthesizer)? {
        switch voiceProvider {
        case .server: nil
        case .apple: AppleSynthesizer(voiceID: appleVoice.isEmpty ? nil : appleVoice, language: localeID)
        case .elevenLabs: ElevenLabsSynthesizer(apiKey: apiKey(for: .elevenLabs), voiceID: elevenLabsVoice, language: localeID)
        case .openAI: OpenAISynthesizer(apiKey: apiKey(for: .openAI), voice: openAIVoice)
        }
    }

    /// Server voice: follow `/events`. Any other provider: follow the chat's text and speak it here.
    private func connectVoice() {
        player.stop()
        if voiceProvider != .server {
            stream.stop()
            Task { await startWatcher() }
            return
        }
        watcher?.stop()
        connectVoiceServer()
    }

    private func startWatcher() async {
        guard let cli, let watcher, !environmentID.isEmpty, !botName.isEmpty else { return }
        watcher.synthesizer = makeSynthesizer()
        do {
            let chats = try await cli.json(["bot", "chats", "--bot", botName, "--environment", environmentID],
                                           as: Orca.BotChats.self).chats
            guard let chat = Orca.pickChat(chats, preferredTitle: chatTitle) else { throw OrcaChatSender.Failure.chatNotFound(botName) }
            watcher.start(chatID: chat.id)
            Log.write("following \(botName)/\(chat.title) with \(voiceProvider.title)")
            dispatch(.connectionChanged(true))
        } catch {
            dispatch(.connectionChanged(false))
            report("Voice: \(error.localizedDescription)")
        }
    }

    private func connectVoiceServer() {
        guard let url = URL(string: voiceURL), url.scheme != nil else {
            stream.stop()
            dispatch(.connectionChanged(false))
            return
        }
        player.setServer(url)
        stream.start(baseURL: url)
    }

    private func voiceSignal(_ signal: VoiceStream.Signal) {
        switch signal {
        case .connected:
            Log.write("voice server connected")
            dispatch(.connectionChanged(true))
        case .disconnected:
            dispatch(.connectionChanged(false))
        case .chunk(let id):
            player.receive(chunk: id)
        case .end:
            player.receiveEnd()
        }
    }

    // MARK: State machine

    func dispatch(_ event: Conversation.Event) {
        var machine = conversation
        machine.bargeInSupported = bargeInEnabled
        let effects = machine.handle(event)
        conversation = machine
        if !effects.isEmpty { Log.write("\(event) → \(machine.phase) \(effects)") }
        for effect in effects { perform(effect) }
    }

    private func perform(_ effect: Conversation.Effect) {
        switch effect {
        case .startListening(let mode, let keepPreroll):
            startListening(mode, keepPreroll: keepPreroll)
        case .finishListening:
            finishListening()
        case .cancelListening:
            cancelListening()
        case .stopPlayback:
            player.stop()
            watcher?.cancelSpeech()
        case .holdPlayback(let hold):
            player.held = hold
        case .send(let text):
            send(text)
        case .earcon(let e):
            Earcons.play(e)
        case .armBargeIn(let on):
            bargeInDetector = on && audio.echoCancellation ? Endpointer(config: .bargeIn, startTime: Self.now) : nil
        }
    }

    // MARK: Listening

    private func enqueueSpeech(_ op: @escaping @MainActor () async -> Void) {
        let previous = speechChain
        speechChain = Task { @MainActor in
            await previous?.value
            await op()
        }
    }

    private func startListening(_ mode: Conversation.ListenMode, keepPreroll: Bool) {
        guard speechReady else {
            report("Speech recognition isn't ready")
            // Push-to-talk ends on key release with an empty transcript; hands-free ends now.
            if mode == .handsFree { dispatch(.noSpeechTimeout) }
            return
        }
        let micWasOn = audio.micOn
        listening = true
        liveTranscript = ""
        endpointer = Endpointer(config: mode == .pushToTalk ? .pushToTalk : Endpointer.Config(), startTime: Self.now)
        updateMic()
        enqueueSpeech { [weak self] in
            guard let self, self.listening else { return }
            if let sink = await self.transcriber.begin() {
                self.mic.attach(sink, includePreroll: keepPreroll || (micWasOn && mode == .pushToTalk))
            } else {
                self.report("Speech recognition isn't ready")
            }
        }
    }

    private func finishListening() {
        listening = false
        endpointer = nil
        enqueueSpeech { [weak self] in
            guard let self else { return }
            self.mic.detach()
            let raw = await self.transcriber.finish()
            let text = NameCorrector.correct(raw, names: self.bots.map(\.name) + [self.botName])
            Log.write("heard: \(text)")
            self.liveTranscript = ""
            self.updateMic()
            self.dispatch(.transcript(text))
        }
    }

    private func cancelListening() {
        listening = false
        endpointer = nil
        liveTranscript = ""
        enqueueSpeech { [weak self] in
            guard let self else { return }
            self.mic.detach()
            await self.transcriber.cancel()
            self.updateMic()
        }
    }

    /// The mic is on while listening, and for the whole of conversation mode (so the person
    /// can interrupt). Rebuilding the audio graph would cut the voice, so it waits for silence.
    private func updateMic() {
        let wanted = listening || conversation.conversationMode
        let aec = conversation.conversationMode && bargeInEnabled
        guard wanted != audio.micOn || (wanted && aec != audio.echoCancellation) else { return }
        if player.isPlaying && !listening { return } // retried when playback drains
        let pipeline = mic
        let sink: AudioIO.MicSink = { buffer, time in pipeline.process(buffer, time) }
        audio.setMic(wanted, echoCancellation: aec, sink: wanted ? sink : nil)
        let state = wanted ? "on" : "off"
        let suffix = audio.echoCancellation ? " (echo cancellation)" : ""
        Log.write("mic " + state + suffix)
    }

    private func micLevel(_ level: Float, at t: TimeInterval) {
        micLevel = level
        if listening, var e = endpointer {
            let decision = e.process(levelDB: level, at: t)
            endpointer = e
            switch decision {
            case .endOfUtterance: dispatch(.endOfUtterance)
            case .noSpeechTimeout: dispatch(.noSpeechTimeout)
            default: break
            }
        } else if var b = bargeInDetector, player.isPlaying {
            if b.process(levelDB: level, at: t) == .speechStarted {
                Log.write("barge-in")
                bargeInDetector = nil
                dispatch(.bargeIn)
            } else {
                bargeInDetector = b
            }
        }
    }

    // MARK: Sending

    /// For development only (`defaults write com.chdominguez.Cachalot debugHooks -bool YES`):
    /// drive push-to-talk from the terminal, optionally without sending (`debugDryRun`).
    private func installDebugHooks() {
        guard UserDefaults.standard.bool(forKey: "debugHooks") else { return }
        DistributedNotificationCenter.default().addObserver(
            forName: .init("com.chdominguez.Cachalot.debug"), object: nil, queue: .main
        ) { [weak self] note in
            let command = note.object as? String
            MainActor.assumeIsolated {
                switch command {
                case "down": self?.dispatch(.hotkeyDown)
                case "up": self?.dispatch(.hotkeyUp)
                case "conversation-on": self?.setConversationMode(true)
                case "conversation-off": self?.setConversationMode(false)
                case let c? where c.hasPrefix("speak:"):
                    guard let self, let synth = self.makeSynthesizer() else { return }
                    let text = String(c.dropFirst(6))
                    let player = self.player
                    Task {
                        let t0 = Date()
                        var first = true
                        do {
                            try await synth.synthesize(text) { wav in
                                await MainActor.run {
                                    if first { Log.write("speak: first audio after \(Int(Date().timeIntervalSince(t0) * 1000)) ms"); first = false }
                                    player.enqueue(wav)
                                }
                            }
                            await MainActor.run { player.enqueueEnd() }
                        } catch { Log.write("speak failed: \(error.localizedDescription)") }
                    }
                case "probe":
                    guard let self else { return }
                    Task { _ = await self.sender.probe(bot: self.botName, chatTitle: self.chatTitle.isEmpty ? "Home" : self.chatTitle) }
                default: break
                }
            }
        }
        Log.write("debug hooks enabled")
    }

    private func send(_ text: String) {
        let bot = botName
        if UserDefaults.standard.bool(forKey: "debugDryRun") {
            Log.write("dry run, not sending: \(text)")
            dispatch(.sendFinished(success: true))
            return
        }
        Task {
            do {
                guard let cli else { throw OrcaCLI.Failure.notInstalled }
                let chats = try await cli.json(["bot", "chats", "--bot", bot, "--environment", environmentID],
                                               as: Orca.BotChats.self).chats
                guard let chat = Orca.pickChat(chats, preferredTitle: chatTitle) else {
                    throw OrcaChatSender.Failure.chatNotFound(bot)
                }
                let env = environmentID
                try await sender.send(text, bot: bot, chatTitle: chat.title) { [weak self] in
                    await self?.confirm(text, chatID: chat.id, environment: env, cli: cli) ?? false
                }
                Log.write("delivered to \(bot)/\(chat.title)")
                status = sender.unconfirmed ? "Sent; not confirmed yet" : nil
                watcher?.eager = true
                dispatch(.sendFinished(success: true))
            } catch {
                report("Send: \(error.localizedDescription)")
                dispatch(.sendFinished(success: false))
            }
        }
    }

    /// Reads the chat back through the CLI: the message must be there, as the person's.
    private func confirm(_ text: String, chatID: String, environment: String, cli: OrcaCLI) async -> Bool {
        for _ in 0..<7 {
            if let t = try? await cli.json(["agent", "read", "orca_session_id:\(chatID)", "--environment", environment,
                                            "--limit", "6"], as: Orca.Transcript.self),
               let last = t.lastUserMessage, Orca.sameMessage(last, text) {
                return true
            }
            try? await Task.sleep(for: .milliseconds(700))
        }
        return false
    }

    private func report(_ message: String) {
        Log.write("error: \(message)")
        status = message
    }

    func clearStatus() { status = nil }
}
