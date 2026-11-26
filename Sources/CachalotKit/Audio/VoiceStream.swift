import Foundation
import CachalotCore

/// Follows the voice server's `/events` Server-Sent Events stream and reconnects with backoff.
@MainActor
public final class VoiceStream {
    public enum Signal {
        case connected
        case disconnected
        case chunk(Int)
        case end
    }

    public init() {}
    public var onSignal: ((Signal) -> Void)?
    public var log: (String) -> Void = { print($0) }
    private var task: Task<Void, Never>?

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        // The server pings every 15 s; a minute of silence means the connection is dead.
        config.timeoutIntervalForRequest = 60
        config.timeoutIntervalForResource = .infinity
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: config)
    }()

    public func start(baseURL: URL) {
        stop()
        task = Task { [weak self] in
            var delay: Double = 1
            while !Task.isCancelled {
                let connectedAt = Date()
                await self?.runOnce(baseURL: baseURL)
                if Task.isCancelled { break }
                self?.onSignal?(.disconnected)
                // A connection that lived a while resets the backoff.
                if Date().timeIntervalSince(connectedAt) > 30 { delay = 1 }
                try? await Task.sleep(for: .seconds(delay))
                delay = min(delay * 2, 30)
            }
        }
    }

    public func stop() {
        task?.cancel()
        task = nil
    }

    private func runOnce(baseURL: URL) async {
        var request = URLRequest(url: baseURL.appending(path: "events"))
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        // URLSession hands over the response only once body bytes arrive, and this server's
        // first bytes may be the 15 s ping. A request still alive after 1.5 s is connected.
        var announced = false
        let optimistic = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            announced = true
            self?.onSignal?(.connected)
        }
        defer { optimistic.cancel() }
        do {
            let (bytes, response) = try await Self.session.bytes(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                log("events: HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0)")
                return
            }
            optimistic.cancel()
            if !announced { onSignal?(.connected) }
            var parser = SSEParser()
            var chunk: [UInt8] = []
            chunk.reserveCapacity(256)
            // Read byte-wise: `bytes.lines` drops the blank lines that delimit SSE events.
            for try await byte in bytes {
                chunk.append(byte)
                guard byte == 0x0A || byte == 0x0D else { continue }
                for output in parser.feed(chunk) {
                    guard case .event(let e) = output else { continue }
                    if e.event == "end" {
                        onSignal?(.end)
                    } else if let id = Int(e.data.trimmingCharacters(in: .whitespaces)) {
                        onSignal?(.chunk(id))
                    }
                }
                chunk.removeAll(keepingCapacity: true)
            }
        } catch {
            if !Task.isCancelled { log("events: \(error.localizedDescription)") }
        }
    }
}
