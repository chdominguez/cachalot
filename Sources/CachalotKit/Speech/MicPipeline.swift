import AVFAudio
import Foundation
import CachalotCore
import Speech

/// Runs on the audio thread: measures the level, converts mic audio to the recognizer's
/// format, and either streams it to the recognizer or keeps the last moments in a preroll
/// buffer, so the first syllables of a barge-in aren't lost.
public final class MicPipeline: @unchecked Sendable {
    public init() {}
    private let lock = NSLock()
    private var target: AVAudioFormat?
    private var converter: AVAudioConverter?
    private var converterInput: AVAudioFormat?
    private var sink: AsyncStream<AnalyzerInput>.Continuation?
    private var preroll: [AVAudioPCMBuffer] = []
    private var prerollFrames: AVAudioFrameCount = 0
    private let prerollSeconds: Double = 0.8
    /// Level in dBFS and host time in seconds, delivered on the main queue.
    public var onLevel: (@Sendable (Float, TimeInterval) -> Void)?

    public func setTargetFormat(_ format: AVAudioFormat?) {
        lock.withLock { target = format; converter = nil; preroll.removeAll(); prerollFrames = 0 }
    }

    /// Starts streaming to the recognizer, optionally beginning with the preroll.
    public func attach(_ continuation: AsyncStream<AnalyzerInput>.Continuation, includePreroll: Bool) {
        lock.withLock {
            if includePreroll { preroll.forEach { continuation.yield(AnalyzerInput(buffer: $0)) } }
            preroll.removeAll(); prerollFrames = 0
            sink = continuation
        }
    }

    public func detach() {
        lock.withLock { sink = nil }
    }

    public func process(_ buffer: AVAudioPCMBuffer, _ time: AVAudioTime) {
        guard let channel = buffer.floatChannelData?[0] else { return }
        let level = Endpointer.levelDB(UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
        let seconds = AVAudioTime.seconds(forHostTime: time.hostTime)
        if let onLevel { DispatchQueue.main.async { onLevel(level, seconds) } }

        lock.lock(); defer { lock.unlock() }
        guard let converted = convert(buffer) else { return }
        if let sink {
            sink.yield(AnalyzerInput(buffer: converted))
        } else {
            preroll.append(converted)
            prerollFrames += converted.frameLength
            let limit = AVAudioFrameCount(prerollSeconds * converted.format.sampleRate)
            while prerollFrames > limit, let first = preroll.first {
                prerollFrames -= first.frameLength
                preroll.removeFirst()
            }
        }
    }

    private func convert(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard let target else { return nil }
        // Voice processing can deliver several channels; the first one is the processed voice.
        let source = buffer.format
        if converter == nil || converterInput != source {
            let mono = AVAudioFormat(commonFormat: source.commonFormat, sampleRate: source.sampleRate,
                                     channels: 1, interleaved: false)!
            converter = AVAudioConverter(from: mono, to: target)
            converterInput = source
        }
        guard let converter else { return nil }
        let mono = AVAudioPCMBuffer(pcmFormat: converter.inputFormat, frameCapacity: buffer.frameLength)!
        mono.frameLength = buffer.frameLength
        if let src = buffer.floatChannelData?[0], let dst = mono.floatChannelData?[0] {
            dst.update(from: src, count: Int(buffer.frameLength))
        } else { return nil }

        let ratio = target.sampleRate / source.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 32
        guard let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return nil }
        var consumed = false
        var error: NSError?
        converter.convert(to: out, error: &error) { _, status in
            if consumed { status.pointee = .noDataNow; return nil }
            consumed = true
            status.pointee = .haveData
            return mono
        }
        return error == nil && out.frameLength > 0 ? out : nil
    }
}
