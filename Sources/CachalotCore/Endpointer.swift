import Foundation

/// Decides when the person started talking, when they finished, and when they never spoke.
///
/// Energy-based with an adaptive noise floor, so it works in a quiet room and with a fan on.
/// Transcript updates also count as speech, which keeps a soft-spoken sentence from being cut
/// off when its energy hovers around the threshold.
public struct Endpointer: Sendable {
    public struct Config: Sendable, Equatable {
        /// How far above the noise floor a frame must be to count as speech.
        public var speechMarginDB: Float = 10
        /// The floor never drops below this, so digital silence does not make everything "speech".
        public var minFloorDB: Float = -62
        /// Sustained speech needed before we call it the start of an utterance.
        public var startDuration: TimeInterval = 0.12
        /// Silence after speech that ends the utterance.
        public var endSilence: TimeInterval = 1.5
        /// Give up if no speech starts within this time.
        public var noSpeechTimeout: TimeInterval = 8

        public init() {}

        /// Stricter settings for detecting the person talking over the assistant.
        public static var bargeIn: Config {
            var c = Config()
            c.speechMarginDB = 16
            c.startDuration = 0.3
            c.noSpeechTimeout = .infinity
            return c
        }

        /// Push-to-talk: the person decides when to stop, never time out.
        public static var pushToTalk: Config {
            var c = Config()
            c.endSilence = .infinity
            c.noSpeechTimeout = .infinity
            return c
        }
    }

    public enum Decision: Equatable, Sendable {
        case none
        case speechStarted
        case endOfUtterance
        case noSpeechTimeout
    }

    public let config: Config
    public private(set) var noiseFloorDB: Float
    public private(set) var hasSpeech = false
    private let startTime: TimeInterval
    private var aboveSince: TimeInterval?
    private var lastSpeechAt: TimeInterval
    private var finished = false

    public init(config: Config = Config(), startTime: TimeInterval, initialFloorDB: Float = -50) {
        self.config = config
        self.startTime = startTime
        self.lastSpeechAt = startTime
        self.noiseFloorDB = max(initialFloorDB, config.minFloorDB)
    }

    public var thresholdDB: Float { noiseFloorDB + config.speechMarginDB }

    public mutating func process(levelDB: Float, at t: TimeInterval) -> Decision {
        guard !finished else { return .none }
        let isLoud = levelDB >= thresholdDB

        if isLoud {
            aboveSince = aboveSince ?? t
            lastSpeechAt = t
        } else {
            aboveSince = nil
        }
        // Track the floor: fall quickly toward quieter frames, rise slowly toward louder ones.
        // It also creeps up during "speech", so steady noise (a fan) ends up below threshold;
        // real speech is bursty and keeps crossing it.
        let rate: Float = levelDB < noiseFloorDB ? 0.3 : (isLoud ? 0.004 : 0.02)
        noiseFloorDB = max(config.minFloorDB, noiseFloorDB + (levelDB - noiseFloorDB) * rate)

        if !hasSpeech {
            if let since = aboveSince, t - since >= config.startDuration {
                hasSpeech = true
                return .speechStarted
            }
            if t - startTime >= config.noSpeechTimeout {
                finished = true
                return .noSpeechTimeout
            }
            return .none
        }

        if t - lastSpeechAt >= config.endSilence {
            finished = true
            return .endOfUtterance
        }
        return .none
    }

    /// The recognizer produced new words: the person is still talking.
    public mutating func noteTranscriptActivity(at t: TimeInterval) {
        guard !finished else { return }
        hasSpeech = true
        lastSpeechAt = max(lastSpeechAt, t)
    }

    /// RMS level of a block of samples in dBFS.
    public static func levelDB(_ samples: UnsafeBufferPointer<Float>) -> Float {
        guard !samples.isEmpty else { return -160 }
        var sum: Float = 0
        for s in samples { sum += s * s }
        let rms = (sum / Float(samples.count)).squareRoot()
        return rms > 0 ? 20 * log10(rms) : -160
    }
}
