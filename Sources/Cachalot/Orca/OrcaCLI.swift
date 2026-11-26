import Foundation
import CachalotCore
import CachalotKit

/// Runs the `orca` command-line tool that ships with the Orca desktop app.
struct OrcaCLI: Sendable {
    enum Failure: LocalizedError {
        case notInstalled
        case failed(String)
        case api(Orca.APIError)

        var errorDescription: String? {
            switch self {
            case .notInstalled: "Orca CLI not found"
            case .failed(let s): s
            case .api(let e): e.message
            }
        }
    }

    let executable: URL

    static func locate() -> OrcaCLI? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let candidates = [
            "\(home)/.local/bin/orca",
            "/Applications/Orca.app/Contents/Resources/bin/orca",
            "/opt/homebrew/bin/orca",
            "/usr/local/bin/orca",
        ]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
            .map { OrcaCLI(executable: URL(fileURLWithPath: $0)) }
    }

    /// Runs `orca <args> --json` and decodes the `result` field.
    func json<T: Decodable>(_ args: [String], as: T.Type = T.self, timeout: TimeInterval = 20) async throws -> T {
        let data = try await run(args + ["--json"], timeout: timeout)
        let envelope: Orca.Envelope<T>
        do {
            envelope = try JSONDecoder().decode(Orca.Envelope<T>.self, from: data)
        } catch {
            let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            throw Failure.failed(text.isEmpty ? "orca \(args.prefix(2).joined(separator: " ")) failed" : String(text.prefix(300)))
        }
        if let error = envelope.error { throw Failure.api(error) }
        guard let result = envelope.result else { throw Failure.failed("orca returned no result") }
        return result
    }

    func run(_ args: [String], timeout: TimeInterval) async throws -> Data {
        let process = Process()
        process.executableURL = executable
        process.arguments = args
        var env = ProcessInfo.processInfo.environment
        // Apps launched from Finder get a minimal PATH; the launcher script needs bash and node.
        env["PATH"] = "\(executable.deletingLastPathComponent().path):/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
        process.environment = env
        let out = Pipe()
        process.standardOutput = out
        process.standardError = out
        process.standardInput = FileHandle.nullDevice

        return try await withCheckedThrowingContinuation { cont in
            let collected = DataBox()
            out.fileHandleForReading.readabilityHandler = { h in collected.append(h.availableData) }
            process.terminationHandler = { _ in
                out.fileHandleForReading.readabilityHandler = nil
                collected.append(out.fileHandleForReading.readDataToEndOfFile())
                cont.resume(returning: collected.data)
            }
            do { try process.run() } catch {
                cont.resume(throwing: Failure.notInstalled)
                return
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                if process.isRunning { process.terminate() }
            }
        }
    }
}

private final class DataBox: @unchecked Sendable {
    private let lock = NSLock()
    private var _data = Data()
    func append(_ d: Data) { lock.lock(); _data.append(d); lock.unlock() }
    var data: Data { lock.lock(); defer { lock.unlock() }; return _data }
}
