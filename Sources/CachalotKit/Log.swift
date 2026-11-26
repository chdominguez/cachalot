import Foundation
import os

/// Logs to the unified log and to ~/Library/Logs/Cachalot.log (handy for bug reports).
public enum Log {
    private static let logger = Logger(subsystem: "com.chdominguez.Cachalot", category: "app")
    private static let queue = DispatchQueue(label: "Cachalot.log")
    private static let url: URL = {
        #if os(macOS)
        FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Logs/Cachalot.log")
        #else
        URL.libraryDirectory.appending(path: "Logs/Cachalot.log")
        #endif
    }()
    private static let formatter: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "HH:mm:ss.SSS"; return f
    }()

    public static func write(_ message: String) {
        logger.info("\(message, privacy: .public)")
        let line = "\(formatter.string(from: Date())) \(message)\n"
        queue.async {
            if let h = try? FileHandle(forWritingTo: url) {
                h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.close()
            } else {
                try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? Data(line.utf8).write(to: url)
            }
        }
    }
}
