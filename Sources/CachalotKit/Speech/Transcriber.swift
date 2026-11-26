import AVFAudio
import Foundation
import Speech

/// On-device streaming speech recognition. Audio never leaves the device.
///
/// Uses SpeechAnalyzer/SpeechTranscriber where available (macOS 26, iOS 26) and falls back to
/// SFSpeechRecognizer with on-device recognition required on older iOS.
@MainActor
public final class Transcriber {
    public enum Failure: LocalizedError {
        case unsupportedLocale(String), notAuthorized, onDeviceUnavailable(String)

        public var errorDescription: String? {
            switch self {
            case .unsupportedLocale(let id): "Speech recognition doesn't support \(id)"
            case .notAuthorized: "Allow Speech Recognition for Cachalot in Settings"
            case .onDeviceUnavailable(let id): "On-device recognition for \(id) isn't available. Add the language in Settings → General → Keyboard → Dictation."
            }
        }
    }

    /// Receives converted mic audio on the audio thread.
    public typealias AudioSink = @Sendable (AVAudioPCMBuffer) -> Void

    private var engine: (any RecognitionEngine)?
    public var contextualStrings: [String] = [] { didSet { engine?.contextualStrings = contextualStrings } }
    public var log: (String) -> Void = { print($0) } { didSet { engine?.log = log } }
    /// Called with the running transcript whenever it changes.
    public var onText: ((String) -> Void)? { didSet { engine?.onText = onText } }

    public init() {}

    /// The format the recognizer wants its audio in.
    public var analyzerFormat: AVAudioFormat? { engine?.format }

    public func prepare(localeID: String, progress: @escaping (String?) -> Void) async throws {
        let engine: any RecognitionEngine
        if #available(macOS 26.0, iOS 26.0, *) {
            engine = AnalyzerEngine()
        } else {
            engine = LegacyEngine()
        }
        engine.log = log
        engine.onText = onText
        engine.contextualStrings = contextualStrings
        try await engine.prepare(localeID: localeID, progress: progress)
        self.engine = engine
    }

    public func begin() async -> AudioSink? { await engine?.begin() }
    public func finish() async -> String { await engine?.finish() ?? "" }
    public func cancel() async { await engine?.cancel() }

    static func authorize() async -> Bool {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized: return true
        case .notDetermined:
            return await withCheckedContinuation { cont in
                SFSpeechRecognizer.requestAuthorization { cont.resume(returning: $0 == .authorized) }
            }
        default: return false
        }
    }
}

@MainActor
protocol RecognitionEngine: AnyObject {
    var format: AVAudioFormat? { get }
    var contextualStrings: [String] { get set }
    var log: (String) -> Void { get set }
    var onText: ((String) -> Void)? { get set }
    func prepare(localeID: String, progress: @escaping (String?) -> Void) async throws
    func begin() async -> Transcriber.AudioSink?
    func finish() async -> String
    func cancel() async
}

// MARK: - SpeechAnalyzer (macOS 26 / iOS 26)

@available(macOS 26.0, iOS 26.0, *)
@MainActor
final class AnalyzerEngine: RecognitionEngine {
    private(set) var format: AVAudioFormat?
    var contextualStrings: [String] = []
    var log: (String) -> Void = { print($0) }
    var onText: ((String) -> Void)?

    private var locale: Locale?
    private var analyzer: SpeechAnalyzer?
    private var input: AsyncStream<AnalyzerInput>.Continuation?
    private var resultsTask: Task<Void, Never>?
    private var startTask: Task<Void, Error>?
    private var finalized = ""
    private var volatile = ""
    private var fed: FrameCounter?
    private var text: String { (finalized + volatile).trimmingCharacters(in: .whitespacesAndNewlines) }

    func prepare(localeID: String, progress: @escaping (String?) -> Void) async throws {
        // SpeechAnalyzer runs on device; a denied legacy permission is logged, not fatal.
        if !(await Transcriber.authorize()) { log("speech recognition permission not granted") }
        guard let resolved = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: localeID)) else {
            throw Transcriber.Failure.unsupportedLocale(localeID)
        }
        let module = makeModule(resolved)
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [module]) {
            progress("Downloading speech model…")
            try await request.downloadAndInstall()
        }
        progress(nil)
        locale = resolved
        format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module])
        log("speech ready: \(resolved.identifier) (SpeechAnalyzer), \(format.map { "\(Int($0.sampleRate)) Hz" } ?? "?")")
    }

    /// The analyzer may wait for its first audio before `start` returns, so it starts in the
    /// background: awaiting it before feeding audio would deadlock.
    func begin() async -> Transcriber.AudioSink? {
        await cancel()
        guard let locale else { return nil }
        let module = makeModule(locale)
        let analyzer = SpeechAnalyzer(modules: [module], options: .init(priority: .userInitiated, modelRetention: .processLifetime))
        let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream()
        finalized = ""; volatile = ""
        self.analyzer = analyzer
        self.input = continuation
        let context = contextualStrings
        startTask = Task {
            if !context.isEmpty {
                let ctx = AnalysisContext()
                ctx.contextualStrings[.general] = context
                try? await analyzer.setContext(ctx)
            }
            try await analyzer.start(inputSequence: stream)
        }
        resultsTask = Task { [weak self] in
            do {
                for try await result in module.results {
                    guard let self else { return }
                    let piece = String(result.text.characters)
                    if result.isFinal { self.finalized += piece; self.volatile = "" } else { self.volatile = piece }
                    self.onText?(self.text)
                }
            } catch {
                self?.log("transcriber: \(error.localizedDescription)")
            }
        }
        let counter = FrameCounter()
        fed = counter
        return { buffer in
            counter.add(Int(buffer.frameLength))
            continuation.yield(AnalyzerInput(buffer: buffer))
        }
    }

    func finish() async -> String {
        input?.finish()
        input = nil
        let analyzer = self.analyzer
        let started = startTask
        let ok = await withTimeout(seconds: 4) {
            _ = try? await started?.value
            try? await analyzer?.finalizeAndFinishThroughEndOfInput()
        }
        if !ok { log("transcriber: finalize timed out") }
        log("transcriber: fed \(fed?.value ?? 0) frames")
        if let task = resultsTask {
            if !(await withTimeout(seconds: 1.5) { await task.value }) { log("transcriber: results timed out") }
        }
        let result = text
        if !ok, let analyzer { await analyzer.cancelAndFinishNow() }
        self.analyzer = nil; resultsTask?.cancel(); resultsTask = nil; startTask = nil
        return result
    }

    func cancel() async {
        input?.finish()
        input = nil
        resultsTask?.cancel(); resultsTask = nil
        startTask?.cancel(); startTask = nil
        if let analyzer { _ = await withTimeout(seconds: 2) { await analyzer.cancelAndFinishNow() } }
        analyzer = nil
        finalized = ""; volatile = ""
    }

    private func makeModule(_ locale: Locale) -> SpeechTranscriber {
        SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [.volatileResults], attributeOptions: [])
    }
}

// MARK: - SFSpeechRecognizer, on device only (iOS 18)

@MainActor
final class LegacyEngine: RecognitionEngine {
    private(set) var format: AVAudioFormat?
    var contextualStrings: [String] = []
    var log: (String) -> Void = { print($0) }
    var onText: ((String) -> Void)?

    private var recognizer: SFSpeechRecognizer?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var text = ""
    private var fed: FrameCounter?
    private var gotFinal = false
    private var finalWaiter: CheckedContinuation<Void, Never>?

    func prepare(localeID: String, progress: @escaping (String?) -> Void) async throws {
        guard await Transcriber.authorize() else { throw Transcriber.Failure.notAuthorized }
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: localeID)) else {
            throw Transcriber.Failure.unsupportedLocale(localeID)
        }
        // Privacy promise: never fall back to Apple's servers.
        guard recognizer.supportsOnDeviceRecognition else { throw Transcriber.Failure.onDeviceUnavailable(localeID) }
        recognizer.defaultTaskHint = .dictation
        self.recognizer = recognizer
        format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false)
        progress(nil)
        log("speech ready: \(localeID) (on-device SFSpeechRecognizer)")
    }

    func begin() async -> Transcriber.AudioSink? {
        await cancel()
        guard let recognizer else { return nil }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        request.contextualStrings = contextualStrings
        text = ""
        gotFinal = false
        self.request = request
        let counter = FrameCounter()
        fed = counter
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            let transcript = result?.bestTranscription.formattedString
            let isFinal = result?.isFinal ?? false
            let errorText = error.map { e -> String in let n = e as NSError; return "\(n.domain) \(n.code): \(n.localizedDescription)" }
            Task { @MainActor in
                guard let self else { return }
                if let errorText { self.log("recognizer error: \(errorText)") }
                if let transcript { self.text = transcript; self.onText?(transcript) }
                if isFinal || error != nil {
                    self.gotFinal = true
                    self.finalWaiter?.resume(); self.finalWaiter = nil
                }
            }
        }
        return { buffer in
            counter.add(Int(buffer.frameLength))
            request.append(buffer)
        }
    }

    func finish() async -> String {
        guard let request else { return text }
        request.endAudio()
        log("transcriber: fed \(fed?.value ?? 0) frames")
        if !gotFinal {
            _ = await withTimeout(seconds: 3) {
                await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                    if self.gotFinal { cont.resume() } else { self.finalWaiter = cont }
                }
            }
        }
        finalWaiter?.resume(); finalWaiter = nil
        let result = text.trimmingCharacters(in: .whitespacesAndNewlines)
        task = nil; self.request = nil
        return result
    }

    func cancel() async {
        task?.cancel(); task = nil
        request?.endAudio(); request = nil
        finalWaiter?.resume(); finalWaiter = nil
        text = ""
    }
}

/// Runs `work`, giving up after `seconds`. Returns false on timeout (the work keeps running detached).
@MainActor
public func withTimeout(seconds: Double, _ work: @escaping @MainActor () async -> Void) async -> Bool {
    await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
        let gate = OnceGate()
        Task { @MainActor in
            await work()
            if gate.claim() { cont.resume(returning: true) }
        }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(seconds))
            if gate.claim() { cont.resume(returning: false) }
        }
    }
}

public final class OnceGate: @unchecked Sendable {
    private let lock = NSLock()
    private var claimed = false
    public func claim() -> Bool { lock.withLock { defer { claimed = true }; return !claimed } }
}

final class FrameCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var n = 0
    func add(_ k: Int) { lock.withLock { n += k } }
    var value: Int { lock.withLock { n } }
}
