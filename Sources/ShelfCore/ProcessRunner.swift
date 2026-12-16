import Foundation

/// Tracks live child processes and temporary directories so app quit leaves zero orphans or stray temp folders.
public actor ProcessRegistry {
    public static let shared = ProcessRegistry()

    private var processes: [UUID: Process] = [:]
    private var tempDirs: [UUID: URL] = [:]

    public func register(process: Process) -> UUID {
        let id = UUID()
        processes[id] = process
        return id
    }

    public func unregister(processID: UUID) {
        processes.removeValue(forKey: processID)
    }

    public func register(tempDir: URL) -> UUID {
        let id = UUID()
        tempDirs[id] = tempDir
        return id
    }

    public func unregister(tempDirID: UUID) {
        tempDirs.removeValue(forKey: tempDirID)
    }

    /// Synchronously-triggerable best-effort termination for app shutdown.
    public func terminateAll() {
        let active = Array(processes.values)
        processes.removeAll()
        for p in active where p.isRunning {
            p.terminate()
        }
        // Brief grace period then SIGKILL stubborn children (e.g. ffmpeg mid-frame)
        let deadline = Date().addingTimeInterval(0.35)
        while Date() < deadline, active.contains(where: \.isRunning) {
            Thread.sleep(forTimeInterval: 0.02)
        }
        for p in active where p.isRunning {
            kill(p.processIdentifier, SIGKILL)
        }

        let dirs = Array(tempDirs.values)
        tempDirs.removeAll()
        for dir in dirs {
            try? FileManager.default.removeItem(at: dir)
        }
    }
}

/// Thread-safe holder coordinating `Process` lifecycle with Swift `Task` cancellation.
private final class CancellableProcessBox: @unchecked Sendable {
    private let lock = NSLock()
    private var process: Process?
    private var cancelled = false

    /// Attaches a process before `run()`. Returns false if the task was already cancelled.
    func attach(_ p: Process) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if cancelled { return false }
        process = p
        return true
    }

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    func cancel() {
        lock.lock()
        cancelled = true
        let p = process
        lock.unlock()
        guard let p, p.isRunning else { return }
        p.terminate()
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.5) {
            if p.isRunning {
                kill(p.processIdentifier, SIGKILL)
            }
        }
    }

    func clear() {
        lock.lock()
        process = nil
        lock.unlock()
    }
}

/// Modern cancellable subprocess runner.
/// Always terminates the child process when the enclosing Swift `Task` is cancelled.
public enum ProcessRunner {
    /// Reads a pipe until EOF, invoking `onLine` for every `\n` or `\r`-terminated chunk without O(n^2) rescanning.
    public static func readLines(_ fh: FileHandle, raw: ((Data) -> Void)? = nil, onLine: (String) -> Void) {
        var buf = Data()
        while true {
            let chunk = fh.availableData
            if chunk.isEmpty { break }
            raw?(chunk)
            var from = chunk.startIndex
            while let i = chunk[from...].firstIndex(where: { $0 == 10 || $0 == 13 }) {
                buf.append(chunk[from..<i])
                if !buf.isEmpty {
                    onLine(String(decoding: buf, as: UTF8.self))
                }
                buf.removeAll(keepingCapacity: true)
                from = chunk.index(after: i)
            }
            buf.append(chunk[from...])
        }
        if !buf.isEmpty {
            onLine(String(decoding: buf, as: UTF8.self))
        }
    }

    @discardableResult
    public static func run(
        _ executable: URL,
        _ args: [String],
        extraEnv: [String: String] = [:],
        workingDirectory: URL? = nil,
        logCategory: String = "Proc",
        logStdout: Bool = false,
        errorFormatter: (@Sendable (String) -> String)? = nil,
        onErrLine: (@Sendable (String) -> Void)? = nil,
        onLine: (@Sendable (String) -> Void)? = nil
    ) async throws -> String {
        try Task.checkCancellation()

        let prettyArgs = args.map { $0.contains(" ") ? "'\($0)'" : $0 }.joined(separator: " ")
        shelfLog("$ \(executable.lastPathComponent) \(prettyArgs)", category: logCategory)

        let box = CancellableProcessBox()
        let processIDBox = OSAllocatedBox<UUID?>(nil)

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { cont in
                DispatchQueue.global(qos: .userInitiated).async {
                    let p = Process()
                    p.executableURL = executable
                    p.arguments = args
                    if let workingDirectory { p.currentDirectoryURL = workingDirectory }

                    var env = ProcessInfo.processInfo.environment
                    let pathComponents = [ShelfPaths.bin.path, ShelfPaths.legacyYTGrabBin.path, "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"]
                    env["PATH"] = pathComponents.joined(separator: ":")
                    if FileManager.default.fileExists(atPath: "/etc/ssl/cert.pem") {
                        env["SSL_CERT_FILE"] = "/etc/ssl/cert.pem"
                    }
                    for (k, v) in extraEnv { env[k] = v }
                    p.environment = env

                    let outPipe = Pipe()
                    let errPipe = Pipe()
                    p.standardOutput = outPipe
                    p.standardError = errPipe
                    p.standardInput = FileHandle.nullDevice

                    guard box.attach(p) else {
                        cont.resume(throwing: CancellationError())
                        return
                    }

                    do {
                        try p.run()
                    } catch {
                        box.clear()
                        cont.resume(throwing: ShelfError("Couldn't start \(executable.lastPathComponent): \(error.localizedDescription)"))
                        return
                    }

                    Task {
                        let id = await ProcessRegistry.shared.register(process: p)
                        processIDBox.set(id)
                        if box.isCancelled {
                            box.cancel()
                        }
                    }

                    // Close parent's write ends so EOF arrives cleanly if child exits
                    try? outPipe.fileHandleForWriting.close()
                    try? errPipe.fileHandleForWriting.close()

                    let errLock = NSLock()
                    var errTail: [String] = []
                    let group = DispatchGroup()
                    group.enter()
                    DispatchQueue.global(qos: .utility).async {
                        readLines(errPipe.fileHandleForReading) { line in
                            onErrLine?(line)
                            if line.hasPrefix("frame=") || line.hasPrefix("size=") { return }
                            shelfLog("  \(line)", category: logCategory)
                            errLock.lock()
                            errTail.append(line)
                            if errTail.count > 20 { errTail.removeFirst() }
                            errLock.unlock()
                        }
                        group.leave()
                    }

                    var stdout = Data()
                    readLines(outPipe.fileHandleForReading, raw: { stdout.append($0) }) { line in
                        if logStdout { shelfLog("  \(line)", category: logCategory) }
                        onLine?(line)
                    }

                    p.waitUntilExit()
                    group.wait()
                    box.clear()

                    if let id = processIDBox.get() {
                        Task { await ProcessRegistry.shared.unregister(processID: id) }
                    }

                    if box.isCancelled {
                        cont.resume(throwing: CancellationError())
                        return
                    }

                    if p.terminationStatus == 0 {
                        cont.resume(returning: String(decoding: stdout, as: UTF8.self))
                    } else {
                        errLock.lock()
                        let tailCopy = errTail
                        errLock.unlock()
                        let errs = tailCopy.filter { $0.contains("ERROR") || $0.lowercased().contains("error") }
                        let rawMsg = (errs.last ?? tailCopy.last ?? "exit code \(p.terminationStatus)")
                            .replacingOccurrences(of: "ERROR: ", with: "")
                        let formatted = errorFormatter?(rawMsg) ?? rawMsg
                        cont.resume(throwing: ShelfError(formatted))
                    }
                }
            }
        } onCancel: {
            box.cancel()
        }
    }
}

/// Minimal locked box for cross-closure value passing on macOS 13+.
private final class OSAllocatedBox<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: T
    init(_ value: T) { self.value = value }
    func get() -> T { lock.lock(); defer { lock.unlock() }; return value }
    func set(_ newValue: T) { lock.lock(); defer { lock.unlock() }; value = newValue }
}
