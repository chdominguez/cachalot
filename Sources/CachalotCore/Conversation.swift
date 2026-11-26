import Foundation

/// The turn-taking brain of the app, as a pure state machine.
///
/// The app feeds it events (hotkey, audio, network, recognizer) and performs the effects it
/// returns. Keeping it free of audio and UI code makes every rule unit testable.
public struct Conversation: Equatable, Sendable {
    public enum Phase: Equatable, Sendable {
        case idle
        case listening(ListenMode)
        /// Mic closed, waiting for the recognizer's final text.
        case transcribing(ListenMode)
        case sending
        /// Message delivered, assistant hasn't started talking yet.
        case waitingForReply
        case speaking
    }

    public enum ListenMode: Equatable, Sendable {
        case pushToTalk
        /// Opened automatically (conversation mode); ends on silence.
        case handsFree
    }

    public enum Event: Equatable, Sendable {
        case hotkeyDown
        case hotkeyUp
        case setConversationMode(Bool)
        case setMuted(Bool)
        case connectionChanged(Bool)
        /// An audio chunk is ready and the player started (or continued) playing.
        case playbackStarted
        /// The player ran out of audio. `replyComplete` is true when an end marker was reached.
        case playbackDrained(replyComplete: Bool)
        /// The person started talking over the assistant (hands-free only).
        case bargeIn
        case endOfUtterance
        case noSpeechTimeout
        case transcript(String)
        case sendFinished(success: Bool)
    }

    public enum Effect: Equatable, Sendable {
        case startListening(ListenMode, keepPreroll: Bool)
        /// Close the mic and produce the final transcript.
        case finishListening
        /// Close the mic and throw the audio away.
        case cancelListening
        case stopPlayback
        /// Don't start new chunks while the person is talking; keep them queued.
        case holdPlayback(Bool)
        case send(String)
        case earcon(Earcon)
        /// Keep the mic hot during playback so the person can interrupt.
        case armBargeIn(Bool)
    }

    public enum Earcon: Equatable, Sendable {
        case listening, sent, error, cancelled
    }

    public enum Indicator: Equatable, Sendable {
        case idle, listening, working, speaking, disconnected
    }

    public private(set) var phase: Phase = .idle
    public private(set) var conversationMode = false
    public private(set) var muted = false
    public private(set) var connected = false
    /// Interrupting by voice needs echo cancellation; the app turns this off if that's unavailable.
    public var bargeInSupported = true

    public init() {}

    public var indicator: Indicator {
        switch phase {
        case .listening: return .listening
        case .transcribing, .sending, .waitingForReply: return .working
        case .speaking: return .speaking
        case .idle: return connected ? .idle : .disconnected
        }
    }

    public mutating func handle(_ event: Event) -> [Effect] {
        switch event {
        case .hotkeyDown:
            switch phase {
            case .listening(.pushToTalk), .transcribing:
                return []
            case .listening(.handsFree):
                phase = .listening(.pushToTalk) // keep the same mic session, now held by the key
                return []
            case .speaking:
                phase = .listening(.pushToTalk)
                return [.stopPlayback, .armBargeIn(false), .holdPlayback(true),
                        .startListening(.pushToTalk, keepPreroll: false), .earcon(.listening)]
            case .idle, .waitingForReply, .sending:
                phase = .listening(.pushToTalk)
                return [.holdPlayback(true), .startListening(.pushToTalk, keepPreroll: false), .earcon(.listening)]
            }

        case .hotkeyUp:
            guard phase == .listening(.pushToTalk) else { return [] }
            phase = .transcribing(.pushToTalk)
            return [.finishListening]

        case .endOfUtterance:
            guard phase == .listening(.handsFree) else { return [] }
            phase = .transcribing(.handsFree)
            return [.finishListening]

        case .noSpeechTimeout:
            guard phase == .listening(.handsFree) else { return [] }
            phase = .idle
            return [.cancelListening, .holdPlayback(false), .earcon(.cancelled)]

        case .transcript(let text):
            guard case .transcribing = phase else { return [] }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                phase = .idle
                return [.holdPlayback(false), .earcon(.cancelled)]
            }
            phase = .sending
            return [.send(trimmed)]

        case .sendFinished(let success):
            guard phase == .sending else { return [] }
            if success {
                phase = .waitingForReply
                return [.holdPlayback(false), .earcon(.sent)]
            }
            phase = .idle
            return [.holdPlayback(false), .earcon(.error)]

        case .playbackStarted:
            switch phase {
            case .idle, .waitingForReply:
                phase = .speaking
                return armIfUseful()
            default:
                return []
            }

        case .playbackDrained(let replyComplete):
            // The end marker can arrive after the last chunk already finished playing.
            let lateEnd = phase == .waitingForReply && replyComplete
            guard phase == .speaking || lateEnd else { return [] }
            if replyComplete && conversationMode && !muted {
                phase = .listening(.handsFree)
                return [.armBargeIn(false), .holdPlayback(true),
                        .startListening(.handsFree, keepPreroll: false), .earcon(.listening)]
            }
            phase = replyComplete ? .idle : .waitingForReply
            return [.armBargeIn(false)]

        case .bargeIn:
            guard phase == .speaking, conversationMode, bargeInSupported else { return [] }
            phase = .listening(.handsFree)
            return [.stopPlayback, .armBargeIn(false), .holdPlayback(true),
                    .startListening(.handsFree, keepPreroll: true)]

        case .setConversationMode(let on):
            guard on != conversationMode else { return [] }
            conversationMode = on
            if on {
                if phase == .idle {
                    phase = .listening(.handsFree)
                    return [.holdPlayback(true), .startListening(.handsFree, keepPreroll: false), .earcon(.listening)]
                }
                if phase == .speaking { return armIfUseful() }
                return []
            }
            switch phase {
            case .listening(.handsFree):
                phase = .idle
                return [.cancelListening, .holdPlayback(false)]
            case .speaking:
                return [.armBargeIn(false)]
            default:
                return []
            }

        case .setMuted(let on):
            muted = on
            guard on else { return [] }
            if phase == .speaking {
                phase = .idle
                return [.stopPlayback, .armBargeIn(false)]
            }
            return [.stopPlayback]

        case .connectionChanged(let up):
            connected = up
            return []
        }
    }

    private func armIfUseful() -> [Effect] {
        conversationMode && bargeInSupported ? [.armBargeIn(true)] : []
    }
}
