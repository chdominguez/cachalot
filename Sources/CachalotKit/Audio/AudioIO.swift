import AVFAudio
import CachalotCore

/// One AVAudioEngine for both directions.
///
/// Playback and microphone share the engine on purpose: with Apple's voice processing enabled
/// on the input, the engine knows exactly what it is playing and cancels it from the mic. That
/// is what lets the person interrupt the assistant by just talking, without the mic hearing
/// the assistant's own voice.
///
/// Touching `inputNode` permanently attaches the mic to an engine, so the graph is rebuilt
/// whenever the mic turns on or off. That way the mic (and the orange indicator) is truly
/// off while idle.
@MainActor
public final class AudioIO {
    /// Receives every mic buffer on the audio thread.
    public typealias MicSink = @Sendable (AVAudioPCMBuffer, AVAudioTime) -> Void

    private var engine = AVAudioEngine()
    private var player = AVAudioPlayerNode()
    private var playerFormat = AVAudioFormat(standardFormatWithSampleRate: 24_000, channels: 1)!
    public private(set) var micOn = false
    public private(set) var echoCancellation = false
    public var log: (String) -> Void = { print($0) }

    /// Buffers scheduled on the player and not yet played back.
    public private(set) var scheduled = 0
    /// Bumped on every stop, so completions of discarded buffers are ignored.
    private var generation = 0
    public var onBufferFinished: (() -> Void)?

    public init() { buildGraph(mic: false, aec: false, sink: nil) }

    // MARK: Playback

    public func play(_ wav: WAV) {
        guard let format = AVAudioFormat(standardFormatWithSampleRate: wav.sampleRate,
                                         channels: AVAudioChannelCount(max(1, wav.channels.count))),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(wav.frameCount))
        else { return }
        buffer.frameLength = AVAudioFrameCount(wav.frameCount)
        for (c, samples) in wav.channels.enumerated() {
            samples.withUnsafeBufferPointer { src in
                buffer.floatChannelData![c].update(from: src.baseAddress!, count: samples.count)
            }
        }
        if playerFormat != format {
            guard scheduled == 0 else { log("dropped audio: format changed mid-reply"); return }
            log("player format: \(Int(format.sampleRate)) Hz, \(format.channelCount) ch")
            playerFormat = format
            engine.disconnectNodeOutput(player)
            engine.connect(player, to: engine.mainMixerNode, format: format)
        }
        startEngine()
        let gen = generation
        scheduled += 1
        player.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.generation == gen else { return }
                self.scheduled -= 1
                self.onBufferFinished?()
            }
        }
        if !player.isPlaying { player.play() }
    }

    public func stopPlayback() {
        generation += 1
        scheduled = 0
        player.stop()
    }

    // MARK: Microphone

    /// Turns the mic on or off. Rebuilding the graph interrupts playback, so the caller
    /// does it when nothing is playing, or after stopping playback.
    public func setMic(_ on: Bool, echoCancellation wantAEC: Bool, sink: MicSink?) {
        if on == micOn && (!on || wantAEC == echoCancellation) {
            if on { installTap(sink) } // same config, new consumer
            return
        }
        stopPlayback()
        engine.stop()
        buildGraph(mic: on, aec: wantAEC, sink: sink)
    }

    private func buildGraph(mic: Bool, aec: Bool, sink: MicSink?) {
        engine = AVAudioEngine()
        player = AVAudioPlayerNode()
        engine.attach(player)
        micOn = mic
        echoCancellation = false

        if mic {
            let input = engine.inputNode
            if aec {
                do {
                    try input.setVoiceProcessingEnabled(true)
                    // Don't duck other apps while the mic is open.
                    input.voiceProcessingOtherAudioDuckingConfiguration =
                        .init(enableAdvancedDucking: false, duckingLevel: .min)
                    echoCancellation = true
                } catch {
                    log("echo cancellation unavailable: \(error)")
                }
            }
            installTap(sink)
        }
        engine.connect(player, to: engine.mainMixerNode, format: playerFormat)
        if mic { startEngine() }
    }

    private func installTap(_ sink: MicSink?) {
        let input = engine.inputNode
        input.removeTap(onBus: 0)
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            log("no microphone input available")
            return
        }
        log("mic input: \(Int(format.sampleRate)) Hz, \(format.channelCount) ch")
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, time in
            sink?(buffer, time)
        }
    }

    private func startEngine() {
        guard !engine.isRunning else { return }
        engine.prepare()
        do { try engine.start() } catch { log("audio engine failed to start: \(error)") }
    }
}
