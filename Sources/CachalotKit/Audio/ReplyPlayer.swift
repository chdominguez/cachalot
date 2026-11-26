import Foundation
import CachalotCore

/// Plays the assistant's reply chunk by chunk, with no gaps.
///
/// Chunks are downloaded ahead of time, a few in parallel, and the next one is scheduled on
/// the player before the current one ends.
@MainActor
public final class ReplyPlayer {
    private let audio: AudioIO
    private var queue = ChunkQueue()
    private var ready: [Int: WAV] = [:]
    private var failed: Set<Int> = []
    private var downloading: [Int: Task<Void, Never>] = [:]
    private var reachedEnd = false
    /// Audio synthesized on this Mac (any voice provider other than the server).
    private enum LocalItem { case audio(WAV), end }
    private var local: [LocalItem] = []
    private var baseURL: URL?

    /// While held (the person is talking), queued audio waits.
    public var held = false { didSet { if !held { pump() } } }
    public var muted = false
    public var onStarted: (() -> Void)?
    public var onDrained: ((_ replyComplete: Bool) -> Void)?
    public var log: (String) -> Void = { print($0) }

    private static let prefetch = 3
    private static let lookahead = 3 // server chunks scheduled on the engine at once

    public init(audio: AudioIO) {
        self.audio = audio
        audio.onBufferFinished = { [weak self] in self?.pump() }
    }

    public var isPlaying: Bool { audio.scheduled > 0 }

    public func setServer(_ url: URL) {
        baseURL = url
        stop()
        queue.reset()
    }

    public func receive(chunk id: Int) {
        guard !muted else { return }
        if queue.receive(chunk: id) == .acceptedAfterRestart {
            log("voice server restarted")
            ready.removeAll(); failed.removeAll()
        }
        pump()
    }

    public func receiveEnd() {
        guard !muted else { return }
        queue.receiveEnd()
        pump()
    }

    /// Synthesizers hand over audio in many small pieces. Playing each as its own buffer
    /// leaves tiny gaps (it sounds cut), so pieces are merged into ≥ 0.3 s buffers first.
    private var pending: WAV?
    private static let minLocalSeconds = 0.3

    public func enqueue(_ wav: WAV) {
        guard !muted, wav.frameCount > 0 else { return }
        if var p = pending, p.sampleRate == wav.sampleRate, p.channels.count == wav.channels.count {
            for c in p.channels.indices { p.channels[c].append(contentsOf: wav.channels[c]) }
            pending = p
        } else {
            flush()
            pending = wav
        }
        // Start speaking quickly; once audio is flowing, use bigger buffers.
        let threshold = isPlaying ? Self.minLocalSeconds : 0.15
        if let p = pending, Double(p.frameCount) / p.sampleRate >= threshold { flush() }
    }

    /// Plays whatever is merged so far (end of a sentence).
    public func flush() {
        guard let p = pending else { return }
        pending = nil
        local.append(.audio(p))
        pump()
    }

    public func enqueueEnd() {
        guard !muted else { return }
        flush()
        local.append(.end)
        pump()
    }

    /// Stops the voice now and forgets what was queued.
    public func stop() {
        pending = nil
        local.removeAll()
        queue.flush()
        downloading.values.forEach { $0.cancel() }
        downloading.removeAll(); ready.removeAll(); failed.removeAll()
        reachedEnd = false
        active = false
        drainCheck?.cancel(); drainCheck = nil
        audio.stopPlayback()
    }

    /// Something played since the last drain report.
    private var active = false

    private func pump() {
        prefetch()
        guard !held else { return }
        let wasPlaying = audio.scheduled > 0
        // Local audio is already in memory: hand all of it to the engine so it plays seamlessly.
        while !local.isEmpty {
            switch local.removeFirst() {
            case .end: reachedEnd = true
            case .audio(let wav):
                reachedEnd = false
                active = true
                audio.play(wav)
            }
        }
        fill: while audio.scheduled < Self.lookahead, local.isEmpty, let item = queue.items.first {
            switch item {
            case .end:
                _ = queue.next()
                reachedEnd = true
            case .chunk(let id):
                if failed.remove(id) != nil { _ = queue.next(); continue }
                guard let wav = ready.removeValue(forKey: id) else { break fill } // still downloading
                _ = queue.next()
                reachedEnd = false
                active = true
                audio.play(wav)
            }
        }
        if !wasPlaying && audio.scheduled > 0 { onStarted?() }
        // Drained: nothing playing and nothing left to play. (A chunk still downloading is not a drain.)
        if audio.scheduled == 0 && queue.isEmpty && local.isEmpty && (active || reachedEnd) {
            if reachedEnd {
                reportDrain()
            } else if drainCheck == nil {
                // A short gap between pieces isn't the end: wait a moment before saying so.
                drainCheck = Task { [weak self] in
                    try? await Task.sleep(for: .milliseconds(400))
                    guard let self, !Task.isCancelled else { return }
                    self.drainCheck = nil
                    if self.audio.scheduled == 0 && self.queue.isEmpty && self.local.isEmpty && (self.active || self.reachedEnd) {
                        self.reportDrain()
                    }
                }
            }
        } else if audio.scheduled > 0 {
            drainCheck?.cancel(); drainCheck = nil
        }
    }

    private var drainCheck: Task<Void, Never>?

    private func reportDrain() {
        drainCheck?.cancel(); drainCheck = nil
        let complete = reachedEnd
        active = false
        reachedEnd = false
        onDrained?(complete)
    }

    private func prefetch() {
        guard let baseURL else { return }
        for id in queue.upcomingChunks(limit: Self.prefetch)
        where ready[id] == nil && downloading[id] == nil && !failed.contains(id) {
            let url = baseURL.appending(path: "a/\(id)")
            downloading[id] = Task { [weak self] in
                var result: WAV?
                for attempt in 0..<3 where result == nil && !Task.isCancelled {
                    do {
                        let (data, response) = try await URLSession.shared.data(from: url)
                        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                        if status == 404 { break } // expired on the server: skip it
                        if status == 200 { result = try WAV(data: data) }
                    } catch {
                        try? await Task.sleep(for: .milliseconds(200 * (attempt + 1)))
                    }
                }
                guard let self, !Task.isCancelled else { return }
                self.downloading[id] = nil
                if let result { self.ready[id] = result } else { self.failed.insert(id); self.log("chunk \(id) unavailable") }
                self.pump()
            }
        }
    }
}
