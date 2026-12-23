import CryptoKit
import Foundation
import ShelfCore

/// Compiles a personal Swift tool on this Mac, using Apple's free Command Line Tools or Xcode.
/// The result is kept in Caches and reused until the tool's code or the kit changes.
public enum BrainBuilder {
    static let missingCompiler = "Swift tools need Apple's free Command Line Tools. Open Terminal, run “xcode-select --install”, then try again."

    /// The kit's source files: inside the app, or in the repository when running tests.
    public static var kitFiles: [URL] {
        let fm = FileManager.default
        if let bundled = Bundle.main.resourceURL?.appendingPathComponent("SlopKit"),
           let files = try? fm.contentsOfDirectory(at: bundled, includingPropertiesForKeys: nil), !files.isEmpty {
            return files.filter { $0.pathExtension == "swift" }.sorted { $0.path < $1.path }
        }
        #if DEBUG
        let sources = repository.appendingPathComponent("Sources")
        return ["SlopWire", "SlopKit"].flatMap {
            (try? fm.contentsOfDirectory(at: sources.appendingPathComponent($0), includingPropertiesForKeys: nil)) ?? []
        }.filter { $0.pathExtension == "swift" }.sorted { $0.path < $1.path }
        #else
        return []
        #endif
    }
    #if DEBUG
    // Left out of finished builds, where it would record the developer's home folder path
    private static let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    #endif

    /// What a coding agent needs to know to write a tool.
    public static var guide: String? { resource("GUIDE.md").flatMap { try? String(contentsOf: $0, encoding: .utf8) } }
    /// Cookr, a small game that shows how the parts of a tool are used.
    public static var example: URL? { resource("Cookr") }
    private static func resource(_ name: String) -> URL? {
        var places = [Bundle.main.resourceURL?.appendingPathComponent("SlopKit/\(name)")]
        #if DEBUG
        places.append(repository.appendingPathComponent("Resources/SlopKit/\(name)"))
        #endif
        return places.compactMap { $0 }.first { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// What Activity Monitor shows, such as “Timr (Slop Shelf)”. macOS keeps at most 31 bytes of it.
    public static func programName(_ tool: String) -> String {
        var name = String(tool.components(separatedBy: " (")[0].map { "/:".contains($0) || $0.isNewline ? "-" : $0 }).trimmingCharacters(in: .whitespaces)
        while name.hasPrefix(".") { name.removeFirst() }
        while name.utf8.count > 18 { name.removeLast() }
        return "\(name.isEmpty ? "Tool" : name) (Slop Shelf)"
    }

    static func build(id: String, name: String, folder: URL) async throws -> URL {
        let fm = FileManager.default
        let own = try fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "swift" }.sorted { $0.path < $1.path }
        guard !own.isEmpty else { throw ShelfError("There's no Swift file in this tool's folder yet.") }
        let kit = kitFiles
        guard !kit.isEmpty else { throw ShelfError("This copy of Slop Shelf is missing the files it builds tools with. Download it again.") }
        func currentDigest() throws -> String {
            var hash = SHA256()
            for file in kit + own { hash.update(data: try Data(contentsOf: file)); hash.update(data: Data([0])) }
            return hash.finalize().prefix(8).map { String(format: "%02x", $0) }.joined()
        }
        let digest = try currentDigest()

        let cache = fm.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(ShelfConfig.isTrial ? "SlopShelf Trial" : "SlopShelf", isDirectory: true)
            .appendingPathComponent(id, isDirectory: true)
        let output = cache.appendingPathComponent("build-\(digest)", isDirectory: true).appendingPathComponent(programName(name))
        if fm.isExecutableFile(atPath: output.path) { return output }
        try fm.createDirectory(at: output.deletingLastPathComponent(), withIntermediateDirectories: true)

        // Asking for the developer folder first avoids macOS's surprise "install tools" window
        guard (try? await ProcessRunner.run(URL(fileURLWithPath: "/usr/bin/xcode-select"), ["-p"], logCategory: "Brains")) != nil else {
            throw ShelfError(missingCompiler)
        }
        let temporary = cache.appendingPathComponent("building-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: temporary) }
        let errors = ErrorLines()
        do {
            try await ProcessRunner.run(
                URL(fileURLWithPath: "/usr/bin/xcrun"),
                ["swiftc", "-swift-version", "5", "-O", "-parse-as-library", "-target", "arm64-apple-macosx13.0",
                 "-diagnostic-style", "llvm", "-o", temporary.path] + (kit + own).map(\.path),
                logCategory: "Brains", onErrLine: { errors.add($0) }
            )
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw ShelfError(errors.summary(folder: folder) ?? error.localizedDescription)
        }
        // Saved again while compiling, so this may hold newer code than its name says
        guard (try? currentDigest()) == digest else {
            try Task.checkCancellation()
            return try await build(id: id, name: name, folder: folder)
        }
        // One step, so another copy building the same tool never finds it missing
        guard rename(temporary.path, output.path) == 0 else { throw ShelfError("Couldn't save the finished tool: \(String(cString: strerror(errno)))") }
        // Keep the last few builds, so undoing an edit is instant
        let all = (try? fm.contentsOfDirectory(at: cache, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        // An earlier way of naming them
        for file in all where file.lastPathComponent.hasPrefix("brain-") { try? fm.removeItem(at: file) }
        let old = all.filter { $0.lastPathComponent.hasPrefix("build-") }
            .sorted { modified($0) > modified($1) }
        for file in old.dropFirst(3) { try? fm.removeItem(at: file) }
        return output
    }

    private static func modified(_ url: URL) -> Date {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
    }

    private final class ErrorLines: @unchecked Sendable {
        private let lock = NSLock()
        private var lines: [String] = []
        func add(_ line: String) {
            guard line.contains("error:") else { return }
            lock.lock(); lines.append(line); lock.unlock()
        }
        func summary(folder: URL) -> String? {
            lock.lock(); defer { lock.unlock() }
            guard !lines.isEmpty else { return nil }
            return lines.prefix(4).map { $0.replacingOccurrences(of: folder.path + "/", with: "") }.joined(separator: "\n")
        }
    }
}
