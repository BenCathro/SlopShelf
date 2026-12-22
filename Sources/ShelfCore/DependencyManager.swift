import Foundation

public typealias DownloadProgressHandler = @Sendable (_ label: String, _ written: Int64, _ expected: Int64) -> Void

/// A web page the user can open from an update prompt or notice.
public struct ShelfLink: Identifiable, Equatable, Sendable {
    public let title: String
    public let url: URL
    public var id: String { title + url.absoluteString }

    /// Fails for anything but `https`, since some of these addresses come from servers.
    public init?(_ title: String, url: URL?) {
        guard let url, url.scheme?.lowercased() == "https", url.host != nil else { return nil }
        self.title = title
        self.url = url
    }
}

/// Definition of an on-demand external CLI dependency (e.g., yt-dlp, deno, ffmpeg, rclone).
public struct DependencySpec: Sendable {
    public let name: String
    public let files: [String]
    public let source: String
    public let approxMB: Int
    public let versionArgs: [String]
    public let parseVersion: @Sendable (String) -> String
    public let latestVersion: @Sendable () async throws -> String
    /// Page describing a given version, or the publisher's download page if there isn't one per version.
    public let releasePage: @Sendable (_ version: String) -> URL?
    public let install: @Sendable (_ version: String, _ onProgress: @escaping DownloadProgressHandler) async throws -> Void

    public init(
        name: String,
        files: [String],
        source: String,
        approxMB: Int,
        versionArgs: [String],
        parseVersion: @escaping @Sendable (String) -> String,
        latestVersion: @escaping @Sendable () async throws -> String,
        releasePage: @escaping @Sendable (_ version: String) -> URL?,
        install: @escaping @Sendable (_ version: String, _ onProgress: @escaping DownloadProgressHandler) async throws -> Void
    ) {
        self.name = name
        self.files = files
        self.source = source
        self.approxMB = approxMB
        self.versionArgs = versionArgs
        self.parseVersion = parseVersion
        self.latestVersion = latestVersion
        self.releasePage = releasePage
        self.install = install
    }
}

/// Shared URLSession and atomic, leak-free binary installer/updater for tools.
public enum DependencyManager {
    public static let quickSession: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 10
        return URLSession(configuration: c)
    }()

    public static func githubLatestTag(_ repo: String) async throws -> String {
        guard let url = URL(string: "https://api.github.com/repos/\(repo)/releases/latest") else {
            throw ShelfError("Invalid GitHub repo: \(repo)")
        }
        var req = URLRequest(url: url)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("SlopShelf/\(ShelfConfig.appVersion)", forHTTPHeaderField: "User-Agent")
        let (data, resp) = try await quickSession.data(for: req)
        if let http = resp as? HTTPURLResponse, http.statusCode >= 400 {
            throw ShelfError("GitHub returned HTTP \(http.statusCode) for \(repo)")
        }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tag = json["tag_name"] as? String else {
            throw ShelfError("Couldn't read latest \(repo) version")
        }
        return tag
    }

    private final class DownloadDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
        let label: String
        let onProgress: DownloadProgressHandler
        private let lock = NSLock()
        private var cont: CheckedContinuation<URL, Error>?

        init(label: String, onProgress: @escaping DownloadProgressHandler) {
            self.label = label
            self.onProgress = onProgress
        }

        func setContinuation(_ c: CheckedContinuation<URL, Error>) {
            lock.lock()
            cont = c
            lock.unlock()
        }

        private func takeContinuation() -> CheckedContinuation<URL, Error>? {
            lock.lock()
            defer { lock.unlock() }
            let c = cont
            cont = nil
            return c
        }

        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData _: Int64,
                        totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
            onProgress(label, totalBytesWritten, totalBytesExpectedToWrite)
        }

        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
            if let http = downloadTask.response as? HTTPURLResponse, http.statusCode >= 400 {
                takeContinuation()?.resume(throwing: ShelfError("Download failed (HTTP \(http.statusCode))"))
                return
            }
            let keep = FileManager.default.temporaryDirectory
                .appendingPathComponent("slopshelf-dl-\(UUID().uuidString)")
            do {
                try FileManager.default.moveItem(at: location, to: keep)
                takeContinuation()?.resume(returning: keep)
            } catch {
                takeContinuation()?.resume(throwing: error)
            }
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            if let error {
                takeContinuation()?.resume(throwing: error)
            }
        }
    }

    /// Downloads `urlString` to a temporary file. Caller is responsible for deleting the returned file (`defer`).
    public static func download(
        _ urlString: String,
        label: String,
        onProgress: @escaping DownloadProgressHandler
    ) async throws -> URL {
        guard let url = URL(string: urlString) else {
            throw ShelfError("Invalid download URL: \(urlString)")
        }
        shelfLog("Downloading \(urlString)", category: "Deps")
        let delegate = DownloadDelegate(label: label, onProgress: onProgress)
        let session = URLSession(configuration: .ephemeral, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        onProgress(label, 0, -1)

        var task: URLSessionDownloadTask?
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { cont in
                delegate.setContinuation(cont)
                let t = session.downloadTask(with: url)
                task = t
                t.resume()
            }
        } onCancel: {
            task?.cancel()
        }
    }

    /// Atomically installs one or more binaries (raw or inside a `.zip`) into `ShelfPaths.bin` and cleans up all temp files.
    public static func installBinaries(from downloadedFile: URL, zipped: Bool, names: [String]) async throws {
        let fm = FileManager.default
        defer { try? fm.removeItem(at: downloadedFile) }

        try fm.createDirectory(at: ShelfPaths.bin, withIntermediateDirectories: true)
        var sources: [String: URL] = [:]
        var extractDir: URL?
        defer {
            if let extractDir { try? fm.removeItem(at: extractDir) }
        }

        if zipped {
            let dir = fm.temporaryDirectory.appendingPathComponent("slopshelf-unzip-\(UUID().uuidString)", isDirectory: true)
            extractDir = dir
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            try await ProcessRunner.run(URL(fileURLWithPath: "/usr/bin/ditto"), ["-x", "-k", downloadedFile.path, dir.path], logCategory: "Deps")
            let all = fm.enumerator(at: dir, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? []
            for n in names {
                sources[n] = all.first { $0.lastPathComponent == n }
            }
        } else if let first = names.first {
            sources[first] = downloadedFile
        }

        for n in names {
            guard let src = sources[n] else { throw ShelfError("\(n) wasn't found in the download") }
            let dst = ShelfPaths.installBinary(n)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: src.path)
            _ = try? await ProcessRunner.run(URL(fileURLWithPath: "/usr/bin/xattr"), ["-d", "com.apple.quarantine", src.path], logCategory: "Deps")
            try replaceAtomically(destination: dst, with: src)
        }
    }

    /// Atomically swaps `destination` with `source` (preserves existing item if swap fails).
    public static func replaceAtomically(destination: URL, with source: URL) throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: destination.path) {
            _ = try fm.replaceItemAt(destination, withItemAt: source)
        } else {
            try fm.moveItem(at: source, to: destination)
        }
    }

    public static func installedVersion(_ spec: DependencySpec) async -> String? {
        let fm = FileManager.default
        for f in spec.files where !fm.isExecutableFile(atPath: ShelfPaths.binary(f).path) {
            return nil
        }
        guard let first = spec.files.first,
              let out = try? await ProcessRunner.run(ShelfPaths.binary(first), spec.versionArgs, logCategory: "Deps") else {
            return nil
        }
        let firstLine = out.components(separatedBy: "\n").first ?? ""
        let v = spec.parseVersion(firstLine).trimmingCharacters(in: .whitespacesAndNewlines)
        return v.isEmpty ? nil : v
    }

    public static func allInstalled(_ specs: [DependencySpec]) -> Bool {
        let fm = FileManager.default
        return specs.allSatisfy { spec in
            spec.files.allSatisfy { fm.isExecutableFile(atPath: ShelfPaths.binary($0).path) }
        }
    }
}
