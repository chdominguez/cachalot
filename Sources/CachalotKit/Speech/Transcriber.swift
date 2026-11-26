import AVFAudio
import Foundation
import Speech

/// On-device streaming speech recognition with SpeechAnalyzer/SpeechTranscriber.
/// Audio never leaves the Mac.
@MainActor
public final class Transcriber {
    public enum Failure: LocalizedError {
        case unsupportedLocale(String), notAuthorized

        public var errorDescription: String? {
            switch self {
            case .unsupportedLocale(let id): "Speech recognition doesn't support \(id)"
            case .notAuthorized: "Allow Speech Recognition for Cachalot"
            }
        }
    }

    public init() {}
    public private(set) var locale: Locale?
    private var transcriber: SpeechTranscriber?
    public private(set) var analyzerFormat: AVAudioFormat?
    private var analyzer: SpeechAnalyzer?
    private var input: AsyncStream<AnalyzerInput>.Continuation?
    private var resultsTask: Task<Void, Never>?
    private var finalized = ""
    private var volatile = ""
    public var contextualStrings: [String] = []
    public var log: (String) -> Void = { print($0) }

    /// Called with the running transcript whenever it changes.
    public var onText: ((String) -> Void)?

    public var text: String { (finalized + volatile).trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Resolves the locale and makes sure the on-device model is installed.
    public func prepare(localeID: String, progress: @escaping (String?) -> Void) async throws {
        // SpeechAnalyzer runs on device; a denied legacy permission is logged, not fatal.
        if !(await Self.authorize()) { log("speech recognition permission not granted") }
        guard let resolved = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: localeID)) else {
            throw Failure.unsupportedLocale(localeID)
        }
        let module = makeModule(resolved)
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [module]) {
            progress("Downloading speech model…")
            try await request.downloadAndInstall()
        }
        progress(nil)
        locale = resolved
        transcriber = module
        analyzerFormat = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module])
        log("speech ready: \(resolved.identifier), format \(analyzerFormat.map { "\($0.sampleRate) Hz" } ?? "?")")
    }

    private var startTask: Task<Void, Error>?

    /// Starts a new utterance and returns the sink for converted audio right away.
    /// The analyzer may wait for its first audio before `start` returns, so it starts in the
    /// background: awaiting it before feeding audio would deadlock.
    public func begin() async -> AsyncStream<AnalyzerInput>.Continuation? {
        await cancel()
        guard let locale else { return nil }
        let module = makeModule(locale)
        transcriber = module
        let analyzer = SpeechAnalyzer(
            modules: [module],
            options: .init(priority: .userInitiated, modelRetention: .processLifetime)
        )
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
                    if result.isFinal {
                        self.finalized += piece
                        self.volatile = ""
                    } else {
                        self.volatile = piece
                    }
                    self.onText?(self.text)
                }
            } catch {
                self?.log("transcriber: \(error.localizedDescription)")
            }
        }
        log("transcriber: session started")
        return continuation
    }

    /// Ends the utterance and returns the final transcript. Never takes more than a few seconds.
    public func finish() async -> String {
        input?.finish()
        input = nil
        let analyzer = self.analyzer
        let started = startTask
        let ok = await withTimeout(seconds: 4) {
            _ = try? await started?.value
            try? await analyzer?.finalizeAndFinishThroughEndOfInput()
        }
        if !ok { log("transcriber: finalize timed out") }
        if let task = resultsTask {
            let done = await withTimeout(seconds: 1.5) { await task.value }
            if !done { log("transcriber: results timed out") }
        }
        let result = text
        if !ok, let analyzer { await analyzer.cancelAndFinishNow() }
        self.analyzer = nil; resultsTask?.cancel(); resultsTask = nil; startTask = nil
        return result
    }

    public func cancel() async {
        input?.finish()
        input = nil
        resultsTask?.cancel(); resultsTask = nil
        startTask?.cancel(); startTask = nil
        if let analyzer {
            _ = await withTimeout(seconds: 2) { await analyzer.cancelAndFinishNow() }
        }
        analyzer = nil
        finalized = ""; volatile = ""
    }

    private func makeModule(_ locale: Locale) -> SpeechTranscriber {
        SpeechTranscriber(locale: locale, transcriptionOptions: [],
                          reportingOptions: [.volatileResults], attributeOptions: [])
    }

    private static func authorize() async -> Bool {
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
