import Foundation
import SlopWire

/// Tracks live child processes and temporary directories so app quit leaves zero orphans or stray temp folders.
public actor ProcessRegistry {
    public static let shared = ProcessRegistry()

    private var processes: [UUID: Process] = [:]
    private var tempDirs: [UUID: URL] = [:]
    private var brains: [LineProcess] = []

    public func register(process: Process) -> UUID {
        let id = UUID()
        processes[id] = process
        return id
    }

    public func unregister(processID: UUID) {
        processes.removeValue(forKey: processID)
    }

    fileprivate func register(brain: LineProcess) {
        brains.removeAll { !$0.isRunning }
        brains.append(brain)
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
        // Brains tidy up after themselves when asked, so they get a little longer
        let asked = Date(), running = brains
        brains.removeAll()
        running.forEach { $0.stop(grace: 1.2) }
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
        while running.contains(where: \.isRunning), Date().timeIntervalSince(asked) < 2 {
            Thread.sleep(forTimeInterval: 0.01)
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
/// However the child ends, everything it started is stopped too.
public final class LineProcess: @unchecked Sendable {
    public let pid: Int32
    private let input = Pipe()
    private let writer = DispatchQueue(label: "shelf.lineprocess.write")
    private let lock = NSLock()
    private var queuedBytes = 0
    private var insist = false
    private var gone = false
    private let maxLine: Int

    /// `onLine` and `onExit` are called on background threads. `onExit` receives true if the child crashed or failed,
    /// and comes after its last line and once its helpers have stopped.
    public init(
        _ executable: URL, _ args: [String] = [], env: [String: String] = [:], maxLine: Int,
        onLine: @escaping @Sendable (Data) -> Void,
        onError: @escaping @Sendable (String) -> Void,
        onExit: @escaping @Sendable (_ failed: Bool) -> Void
    ) throws {
        self.maxLine = maxLine
        let output = Pipe(), errors = Pipe()
        // Without this, writing to a child that has just crashed would kill the shelf too
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        pid = try Self.spawn(
            executable, args, env: ProcessInfo.processInfo.environment.merging(env) { $1 },
            files: [input.fileHandleForReading, output.fileHandleForWriting, errors.fileHandleForWriting].map(\.fileDescriptor)
        )
        try? output.fileHandleForWriting.close()
        try? errors.fileHandleForWriting.close()
        try? input.fileHandleForReading.close()

        Thread.detachNewThread {
            ProcessRunner.readLines(errors.fileHandleForReading) { onError(String($0.prefix(500))) }
        }
        let allRead = DispatchSemaphore(value: 0)
        Thread.detachNewThread { [self] in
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
                    killNow()
                    break
                }
            }
            allRead.signal()
        }
        Thread.detachNewThread { [self] in
            // Notice the exit but don't collect it yet, so the number can't be reused while its helpers are found.
            // macOS also returns from this when the child is only paused, so check what happened.
            while true {
                var info = siginfo_t()
                let result = waitid(P_PID, id_t(pid), &info, WEXITED | WNOWAIT)
                if result == 0, [CLD_EXITED, CLD_KILLED, CLD_DUMPED].contains(info.si_code) { break }
                if result == -1, errno == ECHILD { break }
                usleep(50_000)
            }
            lock.lock()
            let grace = insist ? 0 : 0.5
            lock.unlock()
            SlopSession.stopMembers(of: pid, grace: grace)
            _ = allRead.wait(timeout: .now() + 0.5)
            var status: Int32 = 0
            // Never wait while holding the lock: the main thread needs it to stop the child
            var collected = false
            while !collected {
                lock.lock()
                let result = waitpid(pid, &status, WNOHANG)
                collected = result == pid || (result == -1 && errno != EINTR)
                gone = collected
                lock.unlock()
                if !collected { usleep(10_000) }
            }
            onExit(status != 0)
        }
        Task { [self] in await ProcessRegistry.shared.register(brain: self) }
    }

    public var isRunning: Bool { lock.lock(); defer { lock.unlock() }; return !gone }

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
        writer.async { [self] in try? input.fileHandleForWriting.close() }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + grace) { [self] in killNow() }
    }

    /// Its helpers are stopped as soon as it has gone.
    public func killNow() {
        lock.lock()
        defer { lock.unlock() }
        guard !gone else { return }
        insist = true
        kill(pid, SIGKILL)
    }

    /// Like `Process`, but the child leads its own session, which `Process` can't do.
    private static func spawn(_ executable: URL, _ args: [String], env: [String: String], files: [Int32]) throws -> Int32 {
        var actions: posix_spawn_file_actions_t?
        var attributes: posix_spawnattr_t?
        posix_spawn_file_actions_init(&actions)
        posix_spawnattr_init(&attributes)
        defer { posix_spawn_file_actions_destroy(&actions); posix_spawnattr_destroy(&attributes) }
        for (i, fd) in files.enumerated() { posix_spawn_file_actions_adddup2(&actions, fd, Int32(i)) }
        var none = sigset_t(), all = sigset_t()
        sigemptyset(&none)
        sigfillset(&all)
        posix_spawnattr_setsigmask(&attributes, &none)
        posix_spawnattr_setsigdefault(&attributes, &all)
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETSID | POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_SETSIGDEF))
        var argv = ([executable.path] + args).map { strdup($0) } + [nil]
        var envp = env.map { strdup("\($0)=\($1)") } + [nil]
        defer { (argv + envp).forEach { free($0) } }
        var pid: Int32 = 0
        let problem = posix_spawn(&pid, executable.path, &actions, &attributes, &argv, &envp)
        guard problem == 0 else { throw ShelfError("Couldn't start \(executable.lastPathComponent): \(String(cString: strerror(problem)))") }
        return pid
    }
}
