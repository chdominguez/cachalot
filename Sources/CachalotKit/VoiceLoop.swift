import AVFAudio
import CachalotCore
import Foundation

/// The whole talk-listen loop, independent of platform and of how messages reach Orca:
/// the `Conversation` state machine wired to the mic, on-device recognition, the reply player,
/// a voice provider and barge-in. The app supplies `send` and `readTranscript`.
@MainActor
public final class VoiceLoop: ObservableObject {
    @Published public private(set) var conversation = Conversation()
    @Published public private(set) var liveTranscript = ""
    @Published public private(set) var lastSent = ""
    @Published public private(set) var lastReply = ""
    @Published public private(set) var level: Float = -160
    @Published public private(set) var status: String?
    @Published public private(set) var speechReady = false

    public var send: (String) async throws -> Void = { _ in }
    public var onEarcon: (Conversation.Earcon) -> Void = { _ in }
    /// Called before the mic opens or the voice starts, e.g. to configure AVAudioSession on iOS.
    public var prepareAudio: (_ micOn: Bool, _ echoCancellation: Bool) -> Void = { _, _ in }
    public var bargeInEnabled = true
    public var names: [String] = [] { didSet { transcriber.contextualStrings = names } }
    public let log: (String) -> Void

    public let audio = AudioIO()
    public private(set) lazy var player = ReplyPlayer(audio: audio)
    private let transcriber = Transcriber()
    private let mic = MicPipeline()
    private var watcher: ReplyWatcher?
    private var endpointer: Endpointer?
    private var bargeInDetector: Endpointer?
    private var listening = false
    private var speechChain: Task<Void, Never>?

    public init(log: @escaping (String) -> Void = { Log.write($0) }) {
        self.log = log
        audio.log = log; player.log = log; transcriber.log = log
        player.onStarted = { [weak self] in self?.dispatch(.playbackStarted) }
        player.onDrained = { [weak self] complete in
            self?.dispatch(.playbackDrained(replyComplete: complete))
            self?.updateMic()
        }
        mic.onLevel = { [weak self] level, t in MainActor.assumeIsolated { self?.micLevel(level, at: t) } }
        transcriber.onText = { [weak self] text in
            guard let self, self.listening else { return }
            self.liveTranscript = text
            self.endpointer?.noteTranscriptActivity(at: Self.now)
        }
    }

    public static var now: TimeInterval { AVAudioTime.seconds(forHostTime: mach_absolute_time()) }

    // MARK: Setup

    public func prepareSpeech(localeID: String) async {
        do {
            try await transcriber.prepare(localeID: localeID) { [weak self] msg in
                Task { @MainActor in self?.status = msg }
            }
            mic.setTargetFormat(transcriber.analyzerFormat)
            speechReady = true
            status = nil
        } catch {
            speechReady = false
            report("Speech: \(error.localizedDescription)")
        }
    }

    /// Follows `chatID` and speaks new replies with `synthesizer`.
    public func follow(chatID: String, synthesizer: any Synthesizer, read: @escaping ReplyWatcher.ReadTranscript) {
        watcher?.stop()
        let w = ReplyWatcher(player: player, read: read)
        w.log = log
        w.onError = { [weak self] in self?.report("Voice: \($0)") }
        w.onReply = { [weak self] in self?.lastReply = $0 }
        w.synthesizer = synthesizer
        w.start(chatID: chatID)
        watcher = w
        dispatch(.connectionChanged(true))
    }

    public func setSynthesizer(_ synthesizer: any Synthesizer) { watcher?.synthesizer = synthesizer }

    public func stopFollowing() {
        watcher?.stop(); watcher = nil
        dispatch(.connectionChanged(false))
    }

    // MARK: Controls

    public func pressTalk() { dispatch(.hotkeyDown) }
    public func releaseTalk() { dispatch(.hotkeyUp) }

    public func setConversationMode(_ on: Bool) {
        dispatch(.setConversationMode(on))
        updateMic()
    }

    public func setMuted(_ on: Bool) {
        player.muted = on
        if on { watcher?.cancelSpeech() }
        dispatch(.setMuted(on))
    }

    public func clearStatus() { status = nil }

    // MARK: State machine

    public func dispatch(_ event: Conversation.Event) {
        var machine = conversation
        machine.bargeInSupported = bargeInEnabled
        let effects = machine.handle(event)
        conversation = machine
        if !effects.isEmpty { log("\(event) → \(machine.phase)") }
        for effect in effects { perform(effect) }
    }

    private func perform(_ effect: Conversation.Effect) {
        switch effect {
        case .startListening(let mode, let keepPreroll): startListening(mode, keepPreroll: keepPreroll)
        case .finishListening: finishListening()
        case .cancelListening: cancelListening()
        case .stopPlayback: player.stop(); watcher?.cancelSpeech()
        case .holdPlayback(let hold): player.held = hold
        case .send(let text): deliver(text)
        case .earcon(let e): onEarcon(e)
        case .armBargeIn(let on):
            bargeInDetector = on && audio.echoCancellation ? Endpointer(config: .bargeIn, startTime: Self.now) : nil
        }
    }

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
            if mode == .handsFree { dispatch(.noSpeechTimeout) }
            return
        }
        let micWasOn = audio.micOn
        peakLevel = -160
        listening = true
        liveTranscript = ""
        endpointer = Endpointer(config: mode == .pushToTalk ? .pushToTalk : Endpointer.Config(), startTime: Self.now)
        updateMic()
        enqueueSpeech { [weak self] in
            guard let self, self.listening else { return }
            if let sink = await self.transcriber.begin() {
                self.mic.attach(sink, includePreroll: keepPreroll || (micWasOn && mode == .pushToTalk))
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
            let text = NameCorrector.correct(raw, names: self.names)
            self.log("heard: \(text) (peak mic level \(Int(self.peakLevel)) dB)")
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

    private func updateMic() {
        let wanted = listening || conversation.conversationMode
        let aec = conversation.conversationMode && bargeInEnabled
        guard wanted != audio.micOn || (wanted && aec != audio.echoCancellation) else { return }
        if player.isPlaying && !listening { return } // retried when playback drains
        prepareAudio(wanted, aec)
        let pipeline = mic
        let sink: AudioIO.MicSink = { buffer, time in pipeline.process(buffer, time) }
        audio.setMic(wanted, echoCancellation: aec, sink: wanted ? sink : nil)
    }

    private var peakLevel: Float = -160

    private func micLevel(_ value: Float, at t: TimeInterval) {
        level = value
        if listening { peakLevel = max(peakLevel, value) }
        if listening, var e = endpointer {
            let decision = e.process(levelDB: value, at: t)
            endpointer = e
            switch decision {
            case .endOfUtterance: dispatch(.endOfUtterance)
            case .noSpeechTimeout: dispatch(.noSpeechTimeout)
            default: break
            }
        } else if var b = bargeInDetector, player.isPlaying {
            if b.process(levelDB: value, at: t) == .speechStarted {
                bargeInDetector = nil
                dispatch(.bargeIn)
            } else {
                bargeInDetector = b
            }
        }
    }

    private func deliver(_ text: String) {
        Task {
            do {
                try await send(text)
                lastSent = text
                liveTranscript = ""
                watcher?.eager = true
                dispatch(.sendFinished(success: true))
            } catch {
                report("Send: \(error.localizedDescription)")
                dispatch(.sendFinished(success: false))
            }
        }
    }

    private func report(_ message: String) {
        log("error: \(message)")
        status = message
    }
}
