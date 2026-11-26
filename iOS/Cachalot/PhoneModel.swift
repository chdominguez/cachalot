import AVFAudio
import AudioToolbox
import CachalotCore
import CachalotKit
import SwiftUI
import UIKit

/// Everything the iPhone app does: pairing with the Orca server, picking a bot, and running the
/// shared `VoiceLoop` against the bot's chat over the direct encrypted connection.
@MainActor
final class PhoneModel: ObservableObject {
    @Published private(set) var paired = false
    @Published private(set) var bots: [Orca.Bot] = []
    @Published private(set) var connectionError: String?
    @Published private(set) var serverName = ""
    @AppStorage("botName") var botName = ""
    @AppStorage("localeID") var localeID = "es-ES"
    @AppStorage("voiceProvider") var voiceProviderRaw = VoiceProviderKind.apple.rawValue
    @AppStorage("appleVoice") var appleVoice = ""
    @AppStorage("elevenLabsVoice") var elevenLabsVoice = ""
    @AppStorage("openAIVoice") var openAIVoice = "coral"
    @AppStorage("bargeIn") var bargeIn = true { didSet { loop.bargeInEnabled = bargeIn } }

    let loop = VoiceLoop()
    private var orca: OrcaDirect?
    private var chatID: String?
    private static let credentialsKey = "orca-credentials"

    init() {
        loop.bargeInEnabled = bargeIn
        loop.onEarcon = { Self.feedback($0) }
        loop.prepareAudio = { mic, aec in Self.configureSession(mic: mic, echoCancellation: aec) }
        loop.send = { [weak self] text in
            guard let self, let orca = self.orca, let chatID = self.chatID else { throw OrcaRuntimeClient.Failure.notConnected }
            try await orca.send(text, chatID: chatID)
        }
        Self.configureSession(mic: false, echoCancellation: false)
        #if DEBUG
        // Development only: `-cachalotCredentials <base64 JSON>` uses existing credentials as-is
        // (no token exchange), e.g. to try the app in the simulator.
        if let arg = UserDefaults.standard.string(forKey: "cachalotCredentials"),
           let data = Data(base64Encoded: arg),
           let creds = try? JSONDecoder().decode(OrcaRuntimeClient.Credentials.self, from: data) {
            use(creds)
            Task { await loop.prepareSpeech(localeID: localeID) }
            return
        }
        #endif
        if let data = Keychain.get(Self.credentialsKey)?.data(using: .utf8),
           let creds = try? JSONDecoder().decode(OrcaRuntimeClient.Credentials.self, from: data) {
            use(creds)
        }
        Task {
            let granted = await AVAudioApplication.requestRecordPermission()
            Log.write("microphone permission: \(granted ? "granted" : "DENIED")")
            if !granted { connectionError = "Allow the microphone in Settings → Cachalot" }
            await loop.prepareSpeech(localeID: localeID)
        }
    }

    var voiceProvider: VoiceProviderKind {
        get { VoiceProviderKind(rawValue: voiceProviderRaw) ?? .apple }
        set { voiceProviderRaw = newValue.rawValue; loop.setSynthesizer(makeSynthesizer()); objectWillChange.send() }
    }

    // MARK: Pairing

    func pair(link: String) async {
        guard let offer = OrcaPairingOffer(link: link) else {
            connectionError = "That isn't an Orca pairing link"
            return
        }
        do {
            let creds = try await OrcaDirect.pair(with: offer)
            let json = String(decoding: try JSONEncoder().encode(creds), as: UTF8.self)
            Keychain.set(json, for: Self.credentialsKey)
            use(creds)
        } catch {
            connectionError = error.localizedDescription
        }
    }

    func unpair() {
        Keychain.set(nil, for: Self.credentialsKey)
        loop.stopFollowing()
        Task { await orca?.disconnect() }
        orca = nil; chatID = nil; bots = []
        paired = false
    }

    private func use(_ creds: OrcaRuntimeClient.Credentials) {
        orca = OrcaDirect(credentials: creds)
        serverName = URL(string: creds.endpoint)?.host ?? creds.endpoint
        paired = true
        Task { await connect() }
    }

    // MARK: Connection

    func connect() async {
        guard let orca else { return }
        do {
            bots = try await orca.bots()
            if !bots.contains(where: { $0.name == botName }), let first = bots.first { botName = first.name }
            try await selectBot(botName)
            connectionError = nil
        } catch {
            connectionError = error.localizedDescription
            loop.dispatch(.connectionChanged(false))
        }
    }

    func selectBot(_ name: String) async throws {
        guard let orca, let bot = bots.first(where: { $0.name == name }) else { return }
        botName = name
        let chats = try await orca.chats(botId: bot.id)
        guard let chat = Orca.pickChat(chats) else { throw OrcaChatError.noChat(name) }
        chatID = chat.id
        loop.names = bots.map(\.name)
        loop.follow(chatID: chat.id, synthesizer: makeSynthesizer()) { [orca] id in
            try await orca.read(chatID: id)
        }
    }

    // MARK: Voices

    func apiKey(for p: VoiceProviderKind) -> String { Keychain.get(p.rawValue) ?? "" }

    func setAPIKey(_ key: String, for p: VoiceProviderKind) {
        Keychain.set(key.trimmingCharacters(in: .whitespacesAndNewlines), for: p.rawValue)
        loop.setSynthesizer(makeSynthesizer())
    }

    func makeSynthesizer() -> any Synthesizer {
        switch voiceProvider {
        case .elevenLabs: ElevenLabsSynthesizer(apiKey: apiKey(for: .elevenLabs), voiceID: elevenLabsVoice, language: localeID)
        case .openAI: OpenAISynthesizer(apiKey: apiKey(for: .openAI), voice: openAIVoice)
        case .apple, .server: AppleSynthesizer(voiceID: appleVoice.isEmpty ? nil : appleVoice, language: localeID)
        }
    }

    // MARK: Audio session and feedback

    static func configureSession(mic: Bool, echoCancellation: Bool) {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playAndRecord, mode: echoCancellation ? .voiceChat : .spokenAudio,
                                    options: [.defaultToSpeaker, .allowBluetoothA2DP, .duckOthers])
            try session.setActive(true)
        } catch {
            Log.write("audio session: \(error.localizedDescription)")
        }
    }

    static func feedback(_ earcon: Conversation.Earcon) {
        switch earcon {
        case .listening:
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            AudioServicesPlaySystemSound(1113)
        case .sent:
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            AudioServicesPlaySystemSound(1114)
        case .error:
            UINotificationFeedbackGenerator().notificationOccurred(.error)
        case .cancelled:
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        }
    }
}

enum OrcaChatError: LocalizedError {
    case noChat(String)
    var errorDescription: String? {
        switch self { case .noChat(let bot): "\(bot) has no open chat" }
    }
}
