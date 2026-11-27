import Darwin
import Foundation
import PitwallKit
import os

// Card A7. The Local engine as a child process of the app
// (ARCHITECTURE.md section 2: "Local engine: child process of the app").
// Card E32: on the standard root it is a background service (LocalService.swift).

/// Where the Local engine lives.
public struct LocalEngineConfig: Sendable {
    /// The program `pitwalld`.
    public var enginePath: URL
    /// The program `pitwall`.
    public var toolPath: URL
    /// The root folder of the Local engine (CONTRACTS.md section 9.1).
    public var root: URL

    /// With a service, the engine is a LaunchAgent with its Keeper, and it
    /// lives on after the app (card E32). `nil`: decided by the root. The
    /// standard root of the app is a service, and any other root is a child
    /// process of the app, so that a try or a test leaves nothing behind.
    public var service: LocalService?

    public init(enginePath: URL, toolPath: URL, root: URL, service: LocalService? = nil) {
        self.enginePath = enginePath
        self.toolPath = toolPath
        self.root = root
        self.service = service
    }

    /// The service of this engine, when it is one.
    var effectiveService: LocalService? {
        service ?? (root.standardizedFileURL == LocalService.standardRoot.standardizedFileURL ? .standard : nil)
    }

    /// The socket of this engine: `<root>/state/pitwalld.sock`.
    public var socketPath: String {
        root.appendingPathComponent("state/pitwalld.sock").path
    }
}

public enum LocalEngineError: Error, Equatable {
    /// The program is missing or cannot run. The text is the path.
    case notRunnable(String)
    /// The engine ended at once, or the socket did not answer in 10
    /// seconds. The text holds what the engine wrote. An engine that found
    /// another engine on its root ends at once, and says so.
    case didNotStart(String)
    /// `pitwall token new` failed. The text holds what it wrote.
    case noToken(String)
}

/// Starts and stops the Local engine, and makes its host record.
public actor LocalEngine {
    private let config: LocalEngineConfig
    private let tokens: any TokenStore

    private var process: Process?
    private var errorPipe: Pipe?
    /// The standard input of the engine. The engine ends when this closes.
    private var inputPipe: Pipe?
    private var buildString: String?
    private var currentRecord: HostRecord?
    /// The start that is on its way. A second call waits for the same one.
    private var starting: Task<HostRecord, any Error>?
    /// Card A976. Told when a token read begins (`true`) and ends
    /// (`false`), with the record whose token it reads (`onTokenRead`).
    private var tokenRead: @Sendable (HostRecord, Bool) -> Void = { _, _ in }
    /// Card A976c. The actor runs on a queue of its own, never on a thread
    /// of Swift's pool: its start runs programs and waits for them, and reads
    /// a token that may wait for a Keychain prompt.
    private let executorQueue = DispatchSerialQueue(label: "dev.pitwall.local-engine")
    public nonisolated var unownedExecutor: UnownedSerialExecutor { executorQueue.asUnownedSerialExecutor() }

    public init(config: LocalEngineConfig, tokens: any TokenStore) {
        self.config = config
        self.tokens = tokens
    }

    /// Starts `pitwalld --role local --root <root>` as a child process and
    /// waits until its socket takes a connection.
    ///
    /// `record` is the host record of Local from the last run, or `nil` at
    /// the first run. With `nil`, or when `tokens` holds no token for the
    /// record, it runs `pitwall --root <root> token new <name> --device
    /// <deviceID>`, reads the token from the output, and stores it in
    /// `tokens`. The token is never logged and never passed as an argument.
    ///
    /// Returns the record: name "This Mac", short name "This", color
    /// "#60a5fa", the local endpoint.
    public func start(record: HostRecord?) async throws -> HostRecord {
        // This function waits, and the actor takes other calls in that
        // time. A second start then must not make a second engine: it gets
        // the result of the first.
        if let starting { return try await starting.value }
        let task = Task { try await self.startEngine(record: record) }
        starting = task
        defer { starting = nil }
        return try await task.value
    }

    private func startEngine(record: HostRecord?) async throws -> HostRecord {
        // A second start while the engine runs: the same record, and nothing
        // is started (CONTRACTS.md section 12).
        if let process, process.isRunning, let currentRecord {
            return currentRecord
        }
        // Only with a token. After the engine refused the token, the app
        // removed it and asks for a start: this call must go on to the step
        // that makes a new one, although the service still runs.
        if let service = config.effectiveService, let currentRecord, try await readToken(of: currentRecord) != nil,
            LocalService.isLoaded(service.engineLabel), socketReachable(config.socketPath)
        {
            return currentRecord
        }

        guard FileManager.default.isExecutableFile(atPath: config.enginePath.path) else {
            throw LocalEngineError.notRunnable(config.enginePath.path)
        }
        guard FileManager.default.isExecutableFile(atPath: config.toolPath.path) else {
            throw LocalEngineError.notRunnable(config.toolPath.path)
        }

        let buildOutput = try run(config.enginePath, ["--build"])
        var build = buildOutput.stdout
        if build.hasSuffix("\n") { build.removeLast() }
        self.buildString = build

        let record = record ?? HostRecord(
            id: PitwallID.make(),
            name: "This Mac",
            shortName: "This",
            colorHex: "#60a5fa",
            endpoint: .local(socketPath: config.socketPath),
            deviceID: PitwallID.make())

        if try await readToken(of: record) == nil {
            let newToken = try run(config.toolPath, [
                "--root", config.root.path, "token", "new", "This Mac", "--device", record.deviceID,
            ])
            guard newToken.status == 0, let token = tokenFrom(newToken.stdout) else {
                // The token is on stdout: an error carries stderr only.
                throw LocalEngineError.noToken(newToken.stderr)
            }
            try await tokens.writeToken(token, forHost: record.id)
        }

        if let service = config.effectiveService {
            try await startService(service, build: build)
            self.currentRecord = record
            return record
        }

        // An answer on the socket before the engine exists is the answer of
        // another engine. It says nothing about the one that starts now.
        let answeredBefore = socketReachable(config.socketPath)

        let engineProcess = Process()
        engineProcess.executableURL = config.enginePath
        // `--with-parent`: the engine ends when its standard input closes.
        // This actor holds the other end, so the engine never lives on after
        // the app, also when the app crashes (CONTRACTS.md section 9.3).
        engineProcess.arguments = ["--role", "local", "--with-parent", "--root", config.root.path]
        let input = Pipe()
        engineProcess.standardInput = input
        engineProcess.standardOutput = FileHandle.nullDevice
        let pipe = Pipe()
        engineProcess.standardError = pipe
        do {
            try engineProcess.run()
        } catch {
            throw LocalEngineError.notRunnable(config.enginePath.path)
        }
        self.process = engineProcess
        self.errorPipe = pipe
        self.inputPipe = input

        let ready = await socketBecomesReady(engineProcess, answeredBefore: answeredBefore)
        if !ready {
            let text = await terminateEngine()
            throw LocalEngineError.didNotStart(text)
        }
        self.currentRecord = record
        return record
    }

    /// Card A976. `tell` hears of each token read of a start: `true` when it
    /// begins, `false` when it ends. The Keychain may hold a read until the
    /// person answers its prompt, and the app says so in that time. `tell`
    /// runs on no particular thread.
    public func onTokenRead(_ tell: @escaping @Sendable (HostRecord, Bool) -> Void) {
        tokenRead = tell
    }

    /// The token of `record`, read off this actor's thread (card A976): a
    /// Keychain prompt holds neither the main thread nor a thread of Swift's pool.
    private func readToken(of record: HostRecord) async throws -> String? {
        let tell = tokenRead
        tell(record, true)
        defer { tell(record, false) }
        return try await tokens.readToken(forHost: record.id)
    }

    /// The build string of the engine: what `pitwalld --build` prints. `nil`
    /// before the first `start`. The app sends it in `hello`.
    public var build: String? {
        buildString
    }

    /// True while the engine runs: the child process, or the service.
    public var isRunning: Bool {
        if let service = config.effectiveService {
            return LocalService.isLoaded(service.engineLabel) && socketReachable(config.socketPath)
        }
        return process?.isRunning ?? false
    }

    /// The Local engine as a service (card E32). The two programs live at a
    /// fixed place under the root and are replaced by rename. The Keeper is
    /// started when it does not run, and never restarted: it holds the
    /// terminals. The engine is started when it does not run, and started
    /// again when its build is not the build of this app: the terminals live
    /// through that, because the Keeper holds them.
    private func startService(_ service: LocalService, build: String) async throws {
        let bin = config.root.appendingPathComponent("bin")
        let installed = bin.appendingPathComponent("pitwalld")
        var installedBuild = (try? run(installed, ["--build"]))?.stdout ?? ""
        if installedBuild.hasSuffix("\n") { installedBuild.removeLast() }
        let replace = !FileManager.default.isExecutableFile(atPath: installed.path) || installedBuild != build
        do {
            if replace {
                try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
                for (source, name) in [(config.enginePath, "pitwalld"), (config.toolPath, "pitwall")] {
                    let new = bin.appendingPathComponent("\(name).new")
                    try? FileManager.default.removeItem(at: new)
                    try FileManager.default.copyItem(at: source, to: new)
                    // A rename: a program that runs keeps its old file.
                    guard rename(new.path, bin.appendingPathComponent(name).path) == 0 else {
                        throw LocalEngineError.didNotStart("the program \(name) could not be put in place: \(String(cString: strerror(errno)))")
                    }
                }
            }
            let state = config.root.appendingPathComponent("state")
            try FileManager.default.createDirectory(at: state, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let keeperText = LocalService.plistText(
                label: service.keeperLabel, program: installed.path, arguments: ["--role", "keeper", "--root", config.root.path], alwaysAlive: true, logFolder: state.path)
            try LocalService.write(keeperText, to: service.keeperPlist())
            let engineText = LocalService.plistText(
                label: service.engineLabel, program: installed.path, arguments: ["--role", "local", "--root", config.root.path], alwaysAlive: false, logFolder: state.path)
            let engineFileChanged = try LocalService.write(engineText, to: service.enginePlist())

            if !LocalService.isLoaded(service.keeperLabel) {
                let started = LocalService.launchctl(["bootstrap", LocalService.domain, service.keeperPlist().path])
                guard started.status == 0 else { throw LocalEngineError.didNotStart("the Keeper did not start: \(started.error)") }
            }
            let running = LocalService.isLoaded(service.engineLabel) && socketReachable(config.socketPath)
            if !running || replace || engineFileChanged {
                await LocalService.remove(service.engineLabel)
                let started = LocalService.launchctl(["bootstrap", LocalService.domain, service.enginePlist().path])
                guard started.status == 0 else { throw LocalEngineError.didNotStart("the engine did not start: \(started.error)") }
            }
        } catch let error as LocalEngineError {
            throw error
        } catch {
            throw LocalEngineError.didNotStart("the Local engine could not be set up as a service: \(error)")
        }
        let deadline = Date().addingTimeInterval(Limits.handshakeTimeout)
        while Date() < deadline {
            if socketReachable(config.socketPath) { return }
            try? await Task.sleep(for: .milliseconds(100))
        }
        throw LocalEngineError.didNotStart("the Local engine did not answer on its socket. Its log is in \(config.root.path)/state")
    }

    /// Stops the engine: SIGTERM, and SIGKILL after `Limits.engineStopWait`.
    /// Returns when the process is gone.
    public func stop() async {
        // A service lives on after the app: that is its point.
        if config.effectiveService != nil { return }
        _ = await terminateEngine()
    }

    /// Stops the service and removes its two LaunchAgent files. Every
    /// terminal of this engine ends. For tests, and for "remove Pitwall".
    public func removeService() async {
        guard let service = config.effectiveService else { return }
        // The Keeper goes first. An engine that stops while its Keeper
        // lives leaves its terminals to it, and they would then end by a
        // hang-up only, with no stop sequence. The engine looks for its
        // Keeper every `keeperRetry`: after one second more it has seen it
        // go, and it stops its terminals itself.
        let hadKeeper = LocalService.isLoaded(service.keeperLabel)
        await LocalService.remove(service.keeperLabel)
        if hadKeeper, LocalService.isLoaded(service.engineLabel) {
            try? await Task.sleep(for: .seconds(Limits.keeperRetry + 1))
        }
        await LocalService.remove(service.engineLabel)
        try? FileManager.default.removeItem(at: service.enginePlist())
        try? FileManager.default.removeItem(at: service.keeperPlist())
    }

    // MARK: - Private

    /// The second line of `pitwall token new`: "token <token>".
    private func tokenFrom(_ text: String) -> String? {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
        guard lines.count >= 2 else { return nil }
        let prefix = "token "
        guard lines[1].hasPrefix(prefix) else { return nil }
        return String(lines[1].dropFirst(prefix.count))
    }

    private struct CommandOutput {
        let status: Int32
        let stdout: String
        let stderr: String
    }

    /// Runs a program to its end and captures both streams. A pipe is read to
    /// its end before the process is waited for (AGENTS.md: no blocked pipe).
    private func run(_ program: URL, _ arguments: [String]) throws -> CommandOutput {
        let process = Process()
        process.executableURL = program
        process.arguments = arguments
        let out = Pipe()
        let err = Pipe()
        process.standardOutput = out
        process.standardError = err
        do {
            try process.run()
        } catch {
            throw LocalEngineError.notRunnable(program.path)
        }
        let outData = out.fileHandleForReading.readDataToEndOfFile()
        let errData = err.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return CommandOutput(
            status: process.terminationStatus,
            stdout: String(decoding: outData, as: UTF8.self),
            stderr: String(decoding: errData, as: UTF8.self))
    }

    /// Tries a plain connect to the socket every 100 ms for at most 10
    /// seconds. True when the socket answers and the process that this call
    /// started still runs. False when the process ends first, or the time
    /// is over.
    ///
    /// `answeredBefore`: the socket answered before the process existed, so
    /// another engine holds the root. The new engine ends by itself when it
    /// sees that. An answer of the socket proves nothing then, so this only
    /// waits for that end.
    private func socketBecomesReady(_ process: Process, answeredBefore: Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(Limits.handshakeTimeout)
        while Date() < deadline {
            if !process.isRunning { return false }
            // The process is asked again after the answer: an engine that
            // ended between the two looks did not give that answer.
            if !answeredBefore, socketReachable(config.socketPath), process.isRunning { return true }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return false
    }

    /// A plain `socket`, `connect` and `close`: enough to know that the
    /// engine listens.
    private func socketReachable(_ path: String) -> Bool {
        guard var address = Self.socketAddress(path) else { return false }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        let result = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { socketAddress in
                connect(fd, socketAddress, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        return result == 0
    }

    /// The address of the Unix socket at `path`. Nil when the path and its
    /// terminator do not fit in `sun_path`.
    ///
    /// Only the bytes of the path are copied: a C string of a short path
    /// has no bytes behind its terminator to read. The rest of `sun_path`
    /// stays zero, and that zero ends the path.
    static func socketAddress(_ path: String) -> sockaddr_un? {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { return nil }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        return address
    }

    /// SIGTERM, then SIGKILL after `Limits.engineStopWait`, then the pipe to
    /// its end. The stderr is kept: the caller may put it in `didNotStart`.
    ///
    /// The wait covers the whole planned stop of the engine. A kill before
    /// its last step leaves exactly the processes that ignore the first
    /// signals, and no clean-stop marker.
    private func terminateEngine() async -> String {
        guard let process else { return "" }
        if process.isRunning {
            let pid = process.processIdentifier
            process.terminate()
            if await !waitForTermination(process, seconds: Limits.engineStopWait), process.isRunning {
                kill(pid, SIGKILL)
                _ = await waitForTermination(process, seconds: Limits.engineStopWait)
            }
        }
        let text = errorPipe.map {
            String(decoding: $0.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        } ?? ""
        self.process = nil
        self.errorPipe = nil
        self.inputPipe = nil
        return text
    }

    /// Waits for the end without blocking the actor: `terminationHandler`
    /// with a continuation, and a timeout that resumes it too.
    private func waitForTermination(_ process: Process, seconds: TimeInterval) async -> Bool {
        if !process.isRunning { return true }
        let resumed = OSAllocatedUnfairLock(initialState: false)
        return await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            process.terminationHandler = { _ in
                let first = resumed.withLock { state -> Bool in
                    if state { return false }
                    state = true
                    return true
                }
                if first { continuation.resume(returning: true) }
            }
            // The process may have ended before the handler was set: then the
            // handler never runs.
            if !process.isRunning {
                let first = resumed.withLock { state -> Bool in
                    if state { return false }
                    state = true
                    return true
                }
                if first { continuation.resume(returning: true) }
                return
            }
            Task {
                try? await Task.sleep(for: .seconds(seconds))
                let first = resumed.withLock { state -> Bool in
                    if state { return false }
                    state = true
                    return true
                }
                if first { continuation.resume(returning: false) }
            }
        }
    }
}
