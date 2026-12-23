import Darwin
import Foundation
import ShelfCore

/// A running program whose executable lives inside something Deletr is about to remove.
public struct AppProcess: Identifiable, Equatable, Sendable {
    public let pid: pid_t
    /// Real path of the executable. The process title can't be trusted: daemons often rename themselves.
    public let executablePath: String
    /// `AppArtifact.id` of the item the program runs from.
    public let artifactID: String

    public var id: pid_t { pid }
    public var name: String { (executablePath as NSString).lastPathComponent }
}

/// Finds and stops background programs that quitting the main app by bundle ID leaves running.
public enum AppProcessFinder {
    /// Every running program inside `items` (the app itself, helpers, daemons), never this copy of Slop Shelf.
    /// `ownApp` holds the shelf and each built-in tool, which are separate programs.
    public static func running(inside items: [URL], ownApp: URL? = Self.ownApp) -> [AppProcess] {
        let own = ownApp.map { realPath($0.path) + "/" }
        let roots = items.map { (id: $0.standardizedFileURL.path, real: realPath($0.path)) }
        guard !roots.isEmpty else { return [] }
        return allPIDs().compactMap { pid in
            guard pid > 1, pid != getpid(), let path = executablePath(of: pid),
                  own.map({ !path.hasPrefix($0) }) ?? true,
                  let root = roots.first(where: { path == $0.real || path.hasPrefix($0.real + "/") }) else { return nil }
            return AppProcess(pid: pid, executablePath: path, artifactID: root.id)
        }
    }

    public static let ownApp: URL? = Bundle.main.bundlePath.hasSuffix(".app") ? Bundle.main.bundleURL : nil

    /// Asks everything inside `items` to quit, then forces whatever is left. Returns what couldn't be stopped
    /// (normally programs owned by the system). Looks again before each signal, so a program restarted
    /// by its supervisor is caught and a recycled process number is never signalled.
    /// If Deletr itself is being stopped, it gives up at once and forces nothing.
    static func stop(inside items: [URL], grace: TimeInterval = 3) async -> [AppProcess] {
        for (signal, wait) in [(SIGTERM, grace), (SIGKILL, 1)] {
            if Task.isCancelled { break }
            let found = running(inside: items)
            if found.isEmpty { return [] }
            for p in found where kill(p.pid, signal) != 0 {
                shelfLog("Couldn't stop \(p.name) (\(p.pid)): \(String(cString: strerror(errno)))", category: "AppCleanse")
            }
            let deadline = Date().addingTimeInterval(wait)
            while Date() < deadline, !Task.isCancelled {
                if running(inside: items).isEmpty { return [] }
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
        }
        return running(inside: items)
    }

    private static func allPIDs() -> [pid_t] {
        let estimate = proc_listallpids(nil, 0)
        guard estimate > 0 else { return [] }
        // Spare room for programs that start between the two calls
        var pids = [pid_t](repeating: 0, count: Int(estimate) + 256)
        let count = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        return count > 0 ? Array(pids.prefix(Int(count))) : []
    }

    private static func executablePath(of pid: pid_t) -> String? {
        var buf = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        return proc_pidpath(pid, &buf, UInt32(buf.count)) > 0 ? String(cString: buf) : nil
    }

    static func realPath(_ path: String) -> String {
        guard let real = realpath(path, nil) else { return path }
        defer { free(real) }
        return String(cString: real)
    }
}
