import Foundation

/// Thread-safe, rotating logger with a single reused formatter and privacy-safe log extraction for feedback reports.
public final class ShelfLogger: @unchecked Sendable {
    public static let shared = ShelfLogger()

    private let queue = DispatchQueue(label: "local.slopshelf.logger")
    private let formatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f
    }()
    private let maxLogBytes: UInt64 = 2 * 1024 * 1024 // 2 MB rotation cap
    private var echoToStderr = false
    private var writesFile = true

    private init() {}

    public func setEchoToStderr(_ enabled: Bool) {
        queue.sync { echoToStderr = enabled }
    }

    /// Brains hand their log lines to the shelf, so only one program ever writes the file.
    public func sendToStderrOnly() { queue.sync { echoToStderr = true; writesFile = false } }

    public func log(_ message: String, category: String = "Shelf") {
        let now = Date()
        queue.async { [self] in
            let line = "[\(formatter.string(from: now))] [\(category)] \(message)\n"
            if echoToStderr {
                FileHandle.standardError.write(Data(line.utf8))
            }
            guard writesFile else { return }
            rotateIfNeeded()
            let url = ShelfPaths.logFile
            if let handle = try? FileHandle(forWritingTo: url) {
                defer { try? handle.close() }
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: Data(line.utf8))
            } else {
                try? line.write(to: url, atomically: true, encoding: .utf8)
            }
        }
    }

    public func flush() {
        queue.sync {}
    }

    /// Returns the last `maxLines` of the log file, optionally redacting the current user's home path.
    public func recentLines(_ maxLines: Int = 40, redacted: Bool = true) -> String {
        queue.sync {
            guard let text = try? String(contentsOf: ShelfPaths.logFile, encoding: .utf8) else {
                return "(no log entries yet)"
            }
            let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
            var tail = lines.suffix(maxLines).joined(separator: "\n")
            if redacted {
                tail = Self.redactForSharing(tail)
            }
            return tail
        }
    }

    public static func redact(_ text: String) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let user = NSUserName()
        var out = text.replacingOccurrences(of: home, with: "~")
        if !user.isEmpty {
            out = out.replacingOccurrences(of: "/Users/\(user)", with: "~")
        }
        return out
    }

    /// For anything that leaves this Mac: also hides internet addresses, which video sites put inside their download links.
    public static func redactForSharing(_ text: String) -> String {
        let hidden = "<address hidden>"
        return [
            ("(?i)(googlevideo\\.com)/[^\\s'\"]+", "$1/…"),
            ("(?i)([/?&;]ip(?:=|/|%3D))[^/&\\s'\"]+", "$1\(hidden)"),
            ("(?<![\\d.])(?!127\\.)(?:\\d{1,3}\\.){3}\\d{1,3}(?![\\d.])", hidden),
            ("(?i)(?<![\\w:])(?:[0-9a-f]{1,4}:){2,7}(?::[0-9a-f]{1,4}){1,5}(?![\\w:])|(?<![\\w:])(?:[0-9a-f]{1,4}:){7}[0-9a-f]{1,4}(?![\\w:])", hidden),
        ].reduce(redact(text)) { $0.replacingOccurrences(of: $1.0, with: $1.1, options: .regularExpression) }
    }

    private func rotateIfNeeded() {
        let fm = FileManager.default
        let url = ShelfPaths.logFile
        guard let attrs = try? fm.attributesOfItem(atPath: url.path),
              let size = attrs[.size] as? UInt64,
              size >= maxLogBytes else { return }
        let backup = ShelfPaths.rotatedLogFile
        try? fm.removeItem(at: backup)
        try? fm.moveItem(at: url, to: backup)
    }
}

public func shelfLog(_ message: String, category: String = "Shelf") {
    ShelfLogger.shared.log(message, category: category)
}
