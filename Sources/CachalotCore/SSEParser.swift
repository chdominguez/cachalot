import Foundation

/// One dispatched Server-Sent Event.
public struct SSEEvent: Equatable, Sendable {
    public var event: String
    public var data: String
    public var id: String?

    public init(event: String = "message", data: String, id: String? = nil) {
        self.event = event
        self.data = data
        self.id = id
    }
}

/// Incremental Server-Sent Events parser (WHATWG spec subset).
///
/// Feed raw bytes as they arrive; complete events come out. Handles CR, LF and
/// CRLF line endings split across chunks, comments (`: ping`), multi-line `data`
/// and default `message` events. Comments are reported so callers can track liveness.
public struct SSEParser: Sendable {
    public enum Output: Equatable, Sendable {
        case event(SSEEvent)
        case comment(String)
    }

    private var buffer: [UInt8] = []
    private var lastWasCR = false
    private var eventType = ""
    private var dataLines: [String] = []
    private var lastId: String?

    public init() {}

    public mutating func feed(_ bytes: some Sequence<UInt8>) -> [Output] {
        var out: [Output] = []
        for byte in bytes {
            if byte == 0x0A { // LF
                if lastWasCR { lastWasCR = false; continue } // CRLF: line already ended at CR
                processLine(&out)
            } else if byte == 0x0D { // CR
                lastWasCR = true
                processLine(&out)
            } else {
                lastWasCR = false
                buffer.append(byte)
            }
        }
        return out
    }

    public mutating func feed(_ string: String) -> [Output] {
        feed(Array(string.utf8))
    }

    /// Clears any partial state, for example after a reconnect.
    public mutating func reset() {
        self = SSEParser()
    }

    private mutating func processLine(_ out: inout [Output]) {
        let line = String(decoding: buffer, as: UTF8.self)
        buffer.removeAll(keepingCapacity: true)

        if line.isEmpty {
            dispatch(&out)
            return
        }
        if line.hasPrefix(":") {
            out.append(.comment(String(line.dropFirst()).trimmingLeadingSpace()))
            return
        }
        let field: String
        var value: String
        if let colon = line.firstIndex(of: ":") {
            field = String(line[..<colon])
            value = String(line[line.index(after: colon)...])
            if value.hasPrefix(" ") { value.removeFirst() }
        } else {
            field = line
            value = ""
        }
        switch field {
        case "event": eventType = value
        case "data": dataLines.append(value)
        case "id": if !value.contains("\0") { lastId = value }
        default: break // "retry" and unknown fields are ignored
        }
    }

    private mutating func dispatch(_ out: inout [Output]) {
        defer { eventType = ""; dataLines = [] }
        guard !dataLines.isEmpty else { return }
        out.append(.event(SSEEvent(
            event: eventType.isEmpty ? "message" : eventType,
            data: dataLines.joined(separator: "\n"),
            id: lastId
        )))
    }
}

private extension String {
    func trimmingLeadingSpace() -> String {
        hasPrefix(" ") ? String(dropFirst()) : self
    }
}
