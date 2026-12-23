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

    public func unregister(process: Process) {
        for (id, p) in processes where p === process { processes.removeValue(forKey: id) }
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
        inheritLoginEnv: Bool = false,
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

        let loginEnv = inheritLoginEnv ? await LoginShellEnvironment.shared.load() : [:]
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
                    for (k, v) in loginEnv { env[k] = v }
                    let defaultPath = [ShelfPaths.bin.path, ShelfPaths.legacyYTGrabBin.path, "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"]
                    if inheritLoginEnv, let existingPath = env["PATH"], !existingPath.isEmpty {
                        let extra = defaultPath.filter { !existingPath.split(separator: ":").contains(Substring($0)) }
                        env["PATH"] = (extra + [existingPath]).joined(separator: ":")
                    } else {
                        env["PATH"] = defaultPath.joined(separator: ":")
                    }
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

/// Captures the user's login-shell environment once so GUI-launched CLI agents inherit variables like `GOOGLE_CLOUD_PROJECT`, `PATH`, or API keys from `~/.zshrc`.
public actor LoginShellEnvironment {
    public static let shared = LoginShellEnvironment()
    private var cached: [String: String]?

    public func load() async -> [String: String] {
        if let cached { return cached }
        let shellPath = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
        let exe = URL(fileURLWithPath: FileManager.default.isExecutableFile(atPath: shellPath) ? shellPath : "/bin/zsh")
        do {
            let cmd = "([ -f ~/.zshrc ] && source ~/.zshrc >/dev/null 2>&1) || true; printf '__SLOP_ENV__'; env -0"
            let output = try await ProcessRunner.run(exe, ["-l", "-c", cmd], logCategory: "Env")
            let payload: Substring
            if let marker = output.range(of: "__SLOP_ENV__") {
                payload = output[marker.upperBound...]
            } else {
                payload = output[...]
            }
            var result: [String: String] = [:]
            for entry in payload.split(separator: "\0") {
                guard let eq = entry.firstIndex(of: "=") else { continue }
                let key = String(entry[..<eq])
                let val = String(entry[entry.index(after: eq)...])
                if !key.isEmpty { result[key] = val }
            }
            cached = result
            return result
        } catch {
            return [:]
        }
    }
}

// MARK: - Two-way Child Process ----------------------------------------------------

/// A long-running child that exchanges lines of text with the shelf (a tool's brain).
/// Reading and writing happen off the main thread, so a slow or stuck child can never hold up the shelf.
public final class LineProcess: @unchecked Sendable {
    private let process = Process()
    private let input = Pipe()
    private let writer = DispatchQueue(label: "shelf.lineprocess.write")
    private let lock = NSLock()
    private var queuedBytes = 0
    private let maxLine: Int

    public var pid: Int32 { process.processIdentifier }

    /// `onLine` and `onExit` are called on background threads. `onExit` receives true if the child crashed or failed.
    public init(
        _ executable: URL, _ args: [String] = [], env: [String: String] = [:], maxLine: Int,
        onLine: @escaping @Sendable (Data) -> Void,
        onError: @escaping @Sendable (String) -> Void,
        onExit: @escaping @Sendable (_ failed: Bool) -> Void
    ) throws {
        self.maxLine = maxLine
        process.executableURL = executable
        process.arguments = args
        process.environment = ProcessInfo.processInfo.environment.merging(env) { $1 }
        let output = Pipe(), errors = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = errors
        // Without this, writing to a child that has just crashed would kill the shelf too
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        try process.run()
        try? output.fileHandleForWriting.close()
        try? errors.fileHandleForWriting.close()
        try? input.fileHandleForReading.close()

        let p = process
        Task { _ = await ProcessRegistry.shared.register(process: p) }
        Thread.detachNewThread {
            ProcessRunner.readLines(errors.fileHandleForReading) { onError(String($0.prefix(500))) }
        }
        Thread.detachNewThread { [maxLine] in
            let fh = output.fileHandleForReading
            var buffer = Data()
            while true {
                let chunk = fh.availableData
                if chunk.isEmpty { break }
                buffer.append(chunk)
                var start = buffer.startIndex
                while let end = buffer[start...].firstIndex(of: 10) {
                    onLine(Data(buffer[start..<end]))
                    start = buffer.index(after: end)
                }
                buffer = Data(buffer[start...])
                if buffer.count > maxLine {
                    kill(p.processIdentifier, SIGKILL)
                    break
                }
            }
            p.waitUntilExit()
            onExit(p.terminationReason == .uncaughtSignal || p.terminationStatus != 0)
            Task { await ProcessRegistry.shared.unregister(process: p) }
        }
    }

    public func write(_ line: Data) {
        lock.lock()
        // A child that has stopped reading would otherwise make this queue grow for ever
        guard queuedBytes < maxLine else { lock.unlock(); return }
        queuedBytes += line.count
        lock.unlock()
        writer.async { [self] in
            try? input.fileHandleForWriting.write(contentsOf: line + Data([10]))
            lock.lock()
            queuedBytes -= line.count
            lock.unlock()
        }
    }

    /// Asks nicely (the child sees its input close), then insists.
    public func stop(grace: Double = 1) {
        let p = process
        // Found first: once the child has gone, its helpers can no longer be traced to it
        let helpers = p.isRunning ? Self.descendants(of: p.processIdentifier) : []
        helpers.forEach { kill($0, SIGTERM) }
        writer.async { [self] in try? input.fileHandleForWriting.close() }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + grace) {
            if p.isRunning { Self.killTree(p.processIdentifier) }
            helpers.forEach { kill($0, SIGKILL) }
        }
    }

    public func killNow() { if process.isRunning { Self.killTree(process.processIdentifier) } }

    /// Also stops any helpers the child started, which would otherwise carry on without it.
    private static func killTree(_ pid: Int32) {
        let helpers = descendants(of: pid)
        kill(pid, SIGKILL)
        helpers.forEach { kill($0, SIGKILL) }
    }

    private static func descendants(of pid: Int32) -> [Int32] {
        var children = [Int32](repeating: 0, count: 256)
        let n = proc_listchildpids(pid, &children, Int32(children.count * MemoryLayout<Int32>.size))
        return children.prefix(max(0, min(Int(n), children.count))).filter { $0 > 0 }.flatMap { [$0] + descendants(of: $0) }
    }
}
