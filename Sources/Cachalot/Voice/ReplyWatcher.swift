import CachalotCore
import Foundation

/// Follows a chat through the Orca CLI and speaks each new reply with the chosen provider.
///
/// Replies are cleaned for speech and split into sentences; the first sentence is sent to the
/// synthesizer as soon as it's known, and the following ones are synthesized while it plays.
@MainActor
final class ReplyWatcher {
    private let cli: OrcaCLI
    private let player: ReplyPlayer
    private var tracker = ReplyTracker()
    private var task: Task<Void, Never>?
    private var speaking: Task<Void, Never>?
    private var pendingText: [String] = []
    private var turnWorking = false
    var synthesizer: (any Synthesizer)?
    var log: (String) -> Void = { print($0) }
    var onError: ((String) -> Void)?
    /// Poll faster right after the person spoke.
    var eager = false

    init(cli: OrcaCLI, player: ReplyPlayer) {
        self.cli = cli
        self.player = player
    }

    func start(chatID: String, environment: String) {
        stop()
        tracker.reset()
        task = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.poll(chatID: chatID, environment: environment)
                let busy = self.eager || self.turnWorking
                try? await Task.sleep(for: .milliseconds(busy ? 700 : 2500))
            }
        }
    }

    func stop() {
        task?.cancel(); task = nil
        cancelSpeech()
    }

    /// Barge-in or mute: drop what was going to be said.
    func cancelSpeech() {
        speaking?.cancel(); speaking = nil
        pendingText.removeAll()
    }

    private func poll(chatID: String, environment: String) async {
        guard let transcript = try? await cli.json(
            ["agent", "read", "orca_session_id:\(chatID)", "--environment", environment, "--limit", "30"],
            as: Orca.Transcript.self, timeout: 10)
        else { return }
        let entries = transcript.entries
            .filter { $0.kind == "message" }
            .map { ReplyTracker.Entry(role: $0.role ?? "", text: $0.text ?? "") }
        let fresh = tracker.newReplies(in: entries)
        let wasWorking = turnWorking
        turnWorking = transcript.state == "working"
        for reply in fresh {
            let pieces = SpeechText.sentences(SpeechText.clean(reply))
            log("reply: \(pieces.count) sentence(s)")
            pendingText.append(contentsOf: pieces)
        }
        if !fresh.isEmpty { eager = false }
        // The turn finished: everything for this reply is queued.
        let ended = (wasWorking && !turnWorking) || (!fresh.isEmpty && !turnWorking)
        if !fresh.isEmpty || ended { drain(endAfter: ended) }
    }

    private var endQueued = false

    private func drain(endAfter: Bool) {
        if endAfter { endQueued = true }
        guard speaking == nil else { return }
        speaking = Task { [weak self] in
            while let self, !Task.isCancelled {
                if self.pendingText.isEmpty {
                    if self.endQueued { self.endQueued = false; self.player.enqueueEnd() }
                    break
                }
                let sentence = self.pendingText.removeFirst()
                guard let synth = self.synthesizer else { break }
                do {
                    try await synth.synthesize(sentence) { wav in
                        await MainActor.run { if !Task.isCancelled { self.player.enqueue(wav) } }
                    }
                    if !Task.isCancelled { self.player.flush() }
                } catch {
                    self.log("voice: \(error.localizedDescription)")
                    self.onError?(error.localizedDescription)
                    self.pendingText.removeAll()
                }
            }
            self?.speaking = nil
            if let self, !self.pendingText.isEmpty || self.endQueued { self.drain(endAfter: false) }
        }
    }
}
