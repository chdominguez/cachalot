import AVFAudio
import CachalotCore
import Foundation

/// Where the assistant's voice comes from.
public enum VoiceProviderKind: String, CaseIterable, Identifiable {
    /// The Linux voice server's `/events` stream (Coordi only).
    case server
    case apple
    case elevenLabs
    case openAI

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .server: "Orca voice server"
        case .apple: "Apple (on device)"
        case .elevenLabs: "ElevenLabs"
        case .openAI: "OpenAI"
        }
    }

    public var needsKey: Bool { self == .elevenLabs || self == .openAI }
}

public struct VoiceOption: Identifiable, Hashable {
    public var id: String
    public var name: String
}

/// Turns text into audio, delivered in pieces as soon as each is ready (streaming).
public protocol Synthesizer: Sendable {
    func synthesize(_ text: String, emit: @escaping @Sendable (WAV) async -> Void) async throws
}

public enum VoiceError: LocalizedError {
    case missingKey(String), http(Int, String)
    public var errorDescription: String? {
        switch self {
        case .missingKey(let p): "Add your \(p) API key in Settings"
        case .http(let code, let body): "Voice service error \(code): \(body.prefix(160))"
        }
    }
}

// MARK: - Apple

public struct AppleSynthesizer: Synthesizer {
    public var voiceID: String?
    public var language: String
    public var rate: Float = AVSpeechUtteranceDefaultSpeechRate

    public init(voiceID: String?, language: String) {
        self.voiceID = voiceID
        self.language = language
    }

    /// The most natural installed voice: premium/Siri over enhanced over compact, exact region first.
    /// (The system default is often a compact voice that sounds robotic.)
    public static func bestVoice(language: String) -> AVSpeechSynthesisVoice? {
        let prefix = String(language.prefix(2))
        let wanted = language.replacingOccurrences(of: "_", with: "-")
        func score(_ v: AVSpeechSynthesisVoice) -> Int {
            var s = v.quality.rawValue * 10
            if v.identifier.contains("siri") || v.identifier.contains("neural") || v.identifier.contains("premium") { s += 15 }
            if v.identifier.contains("eloquence") || v.identifier.contains("compact") { s -= 20 }
            if v.language == wanted { s += 5 }
            return s
        }
        return AVSpeechSynthesisVoice.speechVoices().filter { $0.language.hasPrefix(prefix) }.max { score($0) < score($1) }
            ?? AVSpeechSynthesisVoice(language: language)
    }

    public static func voices(language: String) -> [VoiceOption] {
        let prefix = String(language.prefix(2))
        return AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.hasPrefix(prefix) && !$0.identifier.contains("eloquence") }
            .sorted { ($0.quality.rawValue, $0.name) > ($1.quality.rawValue, $1.name) }
            .map { v in
                let q = v.quality == .premium ? " (Premium)" : v.quality == .enhanced ? " (Enhanced)" : ""
                return VoiceOption(id: v.identifier, name: "\(v.name)\(q) · \(v.language)")
            }
    }

    public func synthesize(_ text: String, emit: @escaping @Sendable (WAV) async -> Void) async throws {
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voiceID.flatMap(AVSpeechSynthesisVoice.init(identifier:)) ?? Self.bestVoice(language: language)
        utterance.rate = rate
        let synth = AVSpeechSynthesizer()
        let stream = AsyncStream<WAV> { cont in
            synth.write(utterance) { buffer in
                guard let pcm = buffer as? AVAudioPCMBuffer, pcm.frameLength > 0 else {
                    cont.finish(); return
                }
                cont.yield(WAV(pcm))
            }
        }
        for await piece in stream { await emit(piece) }
        _ = synth // keep alive until done
    }
}

extension WAV {
    public init(_ pcm: AVAudioPCMBuffer) {
        let n = Int(pcm.frameLength)
        var channels: [[Float]] = []
        if let f = pcm.floatChannelData {
            for c in 0..<Int(pcm.format.channelCount) { channels.append(Array(UnsafeBufferPointer(start: f[c], count: n))) }
        } else if let i = pcm.int16ChannelData {
            for c in 0..<Int(pcm.format.channelCount) {
                channels.append(UnsafeBufferPointer(start: i[c], count: n).map { Float($0) / 32768 })
            }
        }
        self.init(sampleRate: pcm.format.sampleRate, channels: channels)
    }

    /// 16-bit little-endian mono PCM.
    public init(pcm16 bytes: [UInt8], sampleRate: Double) {
        var samples = [Float](repeating: 0, count: bytes.count / 2)
        for i in 0..<samples.count {
            samples[i] = Float(Int16(bitPattern: UInt16(bytes[2 * i]) | UInt16(bytes[2 * i + 1]) << 8)) / 32768
        }
        self.init(sampleRate: sampleRate, channels: [samples])
    }
}

// MARK: - Streaming HTTP (ElevenLabs, OpenAI)

/// Both services stream raw 24 kHz 16-bit PCM; pieces are handed on every ~150 ms of audio.
private func streamPCM(_ request: URLRequest, sampleRate: Double = 24_000,
                       emit: @escaping @Sendable (WAV) async -> Void) async throws {
    let (bytes, response) = try await URLSession.shared.bytes(for: request)
    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
    guard status == 200 else {
        var body = ""
        for try await line in bytes.lines { body += line; if body.count > 300 { break } }
        throw VoiceError.http(status, body)
    }
    let pieceBytes = Int(sampleRate) * 2 * 15 / 100
    var buffer: [UInt8] = []
    buffer.reserveCapacity(pieceBytes)
    var first = true
    for try await byte in bytes {
        buffer.append(byte)
        // The first piece is smaller so speech starts as early as possible.
        if buffer.count >= (first ? pieceBytes / 2 : pieceBytes) {
            await emit(WAV(pcm16: buffer, sampleRate: sampleRate))
            buffer.removeAll(keepingCapacity: true)
            first = false
        }
    }
    if buffer.count >= 2 { await emit(WAV(pcm16: Array(buffer.prefix(buffer.count & ~1)), sampleRate: sampleRate)) }
}

public struct ElevenLabsSynthesizer: Synthesizer {
    public var apiKey: String
    public var voiceID: String
    public var model = "eleven_flash_v2_5"
    public var language: String

    public init(apiKey: String, voiceID: String, language: String) {
        self.apiKey = apiKey
        self.voiceID = voiceID
        self.language = language
    }

    public static let defaultVoice = "21m00Tcm4TlvDq8ikWAM" // Rachel; multilingual with Flash v2.5

    public func synthesize(_ text: String, emit: @escaping @Sendable (WAV) async -> Void) async throws {
        guard !apiKey.isEmpty else { throw VoiceError.missingKey("ElevenLabs") }
        // 44.1 kHz sounds noticeably better; plans that don't include it get 24 kHz.
        let rate = Self.hd.value ? 44_100 : 24_000
        do {
            try await stream(text, rate: rate, emit: emit)
        } catch VoiceError.http(let code, _) where rate == 44_100 && (code == 403 || code == 422 || code == 400) {
            Self.hd.value = false
            try await stream(text, rate: 24_000, emit: emit)
        }
    }

    private static let hd = Flag(true)

    private func stream(_ text: String, rate: Int, emit: @escaping @Sendable (WAV) async -> Void) async throws {
        let voice = voiceID.isEmpty ? Self.defaultVoice : voiceID
        var request = URLRequest(url: URL(string:
            "https://api.elevenlabs.io/v1/text-to-speech/\(voice)/stream?output_format=pcm_\(rate)&optimize_streaming_latency=3")!)
        request.httpMethod = "POST"
        request.setValue(apiKey, forHTTPHeaderField: "xi-api-key")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "text": text, "model_id": model, "language_code": String(language.prefix(2)),
        ])
        try await streamPCM(request, sampleRate: Double(rate), emit: emit)
    }

    public static func voices(apiKey: String) async throws -> [VoiceOption] {
        var request = URLRequest(url: URL(string: "https://api.elevenlabs.io/v1/voices")!)
        request.setValue(apiKey, forHTTPHeaderField: "xi-api-key")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw VoiceError.http((response as? HTTPURLResponse)?.statusCode ?? 0, String(decoding: data, as: UTF8.self))
        }
        struct List: Decodable { struct V: Decodable { var voice_id: String; var name: String }; var voices: [V] }
        return try JSONDecoder().decode(List.self, from: data).voices.map { VoiceOption(id: $0.voice_id, name: $0.name) }
    }
}

public struct OpenAISynthesizer: Synthesizer {
    public var apiKey: String
    public var voice: String
    public var model = "gpt-4o-mini-tts"

    public init(apiKey: String, voice: String) {
        self.apiKey = apiKey
        self.voice = voice
    }

    public static let voices = ["alloy", "ash", "ballad", "coral", "echo", "fable", "nova", "onyx", "sage", "shimmer", "verse"]
        .map { VoiceOption(id: $0, name: $0.capitalized) }

    public func synthesize(_ text: String, emit: @escaping @Sendable (WAV) async -> Void) async throws {
        guard !apiKey.isEmpty else { throw VoiceError.missingKey("OpenAI") }
        var request = URLRequest(url: URL(string: "https://api.openai.com/v1/audio/speech")!)
        request.httpMethod = "POST"
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "model": model, "voice": voice.isEmpty ? "coral" : voice, "input": text, "response_format": "pcm",
        ])
        try await streamPCM(request, emit: emit)
    }
}

public final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var _value: Bool
    public init(_ v: Bool) { _value = v }
    public var value: Bool {
        get { lock.withLock { _value } }
        set { lock.withLock { _value = newValue } }
    }
}
