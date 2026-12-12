import Darwin
import Foundation
import BastionKit
import os

// Card A7. The Local engine as a child process of the app
// (ARCHITECTURE.md section 2: "Local engine: child process of the app").
// Card E32: on the standard root it is a background service (LocalService.swift).
// Card A2502: the swap of that service's engine waits for the turns of This
// Mac, keeps the engine of before, and puts it back when the new one does not
// answer (CONTRACTS-25.md section 6).

private let logger = Logger(subsystem: "com.marclamy.bastion.mac", category: "local-engine")

/// Where the Local engine lives.
public struct LocalEngineConfig: Sendable {
    /// The program `bastiond`.
    public var enginePath: URL
    /// The program `bastion`.
    public var toolPath: URL
    /// The root folder of the Local engine (CONTRACTS.md section 9.1).
    public var root: URL

    /// With a service, the engine is a LaunchAgent with its Keeper, and it
    /// lives on after the app (card E32). `nil`: decided by the root. The
    /// standard root of the app is a service, and any other root is a child
    /// process of the app, so that a try or a test leaves nothing behind.
    public var service: LocalService?

    /// Card A2502. A swap of the service's engine that waits for a turn of
    /// This Mac is tried again after this, in seconds. Tests make it short.
    public var swapRetry: TimeInterval

    public init(enginePath: URL, toolPath: URL, root: URL, service: LocalService? = nil, swapRetry: TimeInterval = Limits.localSwapRetry) {
        self.enginePath = enginePath
        self.toolPath = toolPath
        self.root = root
        self.service = service
        self.swapRetry = swapRetry
    }

    /// The service of this engine, when it is one.
    var effectiveService: LocalService? {
        service ?? (root.standardizedFileURL == LocalService.standardRoot.standardizedFileURL ? .standard : nil)
    }

    /// The socket of this engine: `<root>/state/bastiond.sock`.
    public var socketPath: String {
        root.appendingPathComponent("state/bastiond.sock").path
    }
}

public enum LocalEngineError: Error, Equatable {
    /// The program is missing or cannot run. The text is the path.
    case notRunnable(String)
    /// The engine ended at once, or the socket did not answer in 10
    /// seconds. The text holds what the engine wrote. An engine that found
    /// another engine on its root ends at once, and says so.
    case didNotStart(String)
    /// `bastion token new` failed. The text holds what it wrote.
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
    /// Card A2502. The swap that waits for the turns of This Mac. It holds
    /// this actor weakly, so it ends when the actor ends.
    private var waitingSwap: Task<Void, Never>?
    /// Card A2502. The build of this app's engine when it did not answer
    /// after a swap and the engine of before runs in its place (6.3). Nil
    /// while no swap failed. That build is not tried again by this actor.
    public private(set) var failedBuild: String?
    /// Card A976. Told when a token read begins (`true`) and ends
    /// (`false`), with the record whose token it reads (`onTokenRead`).
    private var tokenRead: @Sendable (HostRecord, Bool) -> Void = { _, _ in }
    /// Card A976c. The actor runs on a queue of its own, never on a thread
    /// of Swift's pool: its start runs programs and waits for them, and reads
    /// a token that may wait for a Keychain prompt.
    private let executorQueue = DispatchSerialQueue(label: "com.marclamy.bastion.local-engine")
    public nonisolated var unownedExecutor: UnownedSerialExecutor { executorQueue.asUnownedSerialExecutor() }

    public init(config: LocalEngineConfig, tokens: any TokenStore) {
        self.config = config
        self.tokens = tokens
    }

    deinit {
        waitingSwap?.cancel()
    }

    /// Starts `bastiond --role local --root <root>` as a child process and
    /// waits until its socket takes a connection.
    ///
    /// `record` is the host record of Local from the last run, or `nil` at
    /// the first run. With `nil`, or when `tokens` holds no token for the
    /// record, it runs `bastion --root <root> token new <name> --device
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
            id: BastionID.make(),
            name: "This Mac",
            shortName: "This",
            colorHex: "#60a5fa",
            endpoint: .local(socketPath: config.socketPath),
            deviceID: BastionID.make())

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

    /// The build string of the engine: what `bastiond --build` prints. `nil`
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
    ///
    /// Card A2502: while a chat of This Mac runs a turn, the engine that runs
    /// stays, and the swap is tried again every `swapRetry`.
    private func startService(_ service: LocalService, build: String) async throws {
        let running = serviceRuns(service)
        let decision = swapDecision(bundled: build, running: running)
        try await runService(service, build: build, decision: decision, running: running)
        if decision == .wait { waitForTurns(service, build: build) }
    }

    /// The service with the programs that `decision` gives.
    private func runService(_ service: LocalService, build: String, decision: LocalSwap.Decision, running: Bool) async throws {
        let bin = config.root.appendingPathComponent("bin")
        let installed = bin.appendingPathComponent("bastiond")
        var kept = false
        do {
            if decision == .swap {
                kept = try putInPlace(bin)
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
            // A restart while a turn runs would end it: an engine that waits
            // takes its new file with the swap.
            if decision == .swap || (decision == .keep && (!running || engineFileChanged)) {
                try await restartEngine(service)
            }
        } catch let error as LocalEngineError {
            throw error
        } catch {
            throw LocalEngineError.didNotStart("the Local engine could not be set up as a service: \(error)")
        }
        let noAnswer = LocalEngineError.didNotStart("the Local engine did not answer on its socket. Its log is in \(config.root.path)/state")
        if await engineAnswers() { return }
        guard decision == .swap, kept else { throw noAnswer }

        // 6.3: the engine of before comes back. Without it, a broken engine
        // would stop the app at every start.
        logger.error("the engine of build \(build, privacy: .public) did not answer after the swap: the engine of before goes back")
        do {
            try putBack(bin)
            try await restartEngine(service)
        } catch {
            logger.error("the engine of before could not go back: \(String(describing: error), privacy: .public)")
            throw noAnswer
        }
        guard await engineAnswers() else {
            logger.error("the engine of before did not answer either")
            throw noAnswer
        }
        failedBuild = build
    }

    /// True while the service's engine is loaded and answers on its socket.
    private func serviceRuns(_ service: LocalService) -> Bool {
        LocalService.isLoaded(service.engineLabel) && socketReachable(config.socketPath)
    }

    /// What a start does with the engine of this app (6.1). The turns are
    /// counted only when they matter: the engine runs and its build is not
    /// this app's. An engine that does not run has no turn.
    private func swapDecision(bundled: String, running: Bool) -> LocalSwap.Decision {
        // A build that did not answer once stays out until the app starts
        // again: each try would stop the engine for `handshakeTimeout`.
        if bundled == failedBuild { return .keep }
        let installed = installedBuild()
        let turns = installed != bundled && running ? turnsNow() : 0
        return LocalSwap.decide(installed: installed, bundled: bundled, turns: turns)
    }

    /// What `<root>/bin/bastiond --build` prints, empty when it is not
    /// there or does not answer.
    private func installedBuild() -> String {
        let installed = config.root.appendingPathComponent("bin/bastiond")
        guard FileManager.default.isExecutableFile(atPath: installed.path) else { return "" }
        do {
            let output = try run(installed, ["--build"])
            guard output.status == 0 else {
                logger.error("the installed engine did not tell its build: \(output.stderr, privacy: .public)")
                return ""
            }
            var text = output.stdout
            if text.hasSuffix("\n") { text.removeLast() }
            return text
        } catch {
            logger.error("the installed engine did not run: \(String(describing: error), privacy: .public)")
            return ""
        }
    }

    /// The turns that run on This Mac, by the installed tool. Nil when the
    /// list cannot be read: the swap then goes on, and the reason is logged.
    private func turnsNow() -> Int? {
        let tool = config.root.appendingPathComponent("bin/bastion")
        do {
            let list = try run(tool, ["--root", config.root.path, "chat", "list"])
            guard list.status == 0 else {
                logger.error("`bastion chat list` failed, the swap goes on: \(list.stderr, privacy: .public)")
                return nil
            }
            return LocalSwap.runningTurns(list.stdout)
        } catch {
            logger.error("`bastion chat list` did not run, the swap goes on: \(String(describing: error), privacy: .public)")
            return nil
        }
    }

    /// Tries the swap again every `swapRetry`, until it is done or not
    /// needed. A start that comes in the meantime decides by itself.
    private func waitForTurns(_ service: LocalService, build: String) {
        logger.info("a chat of This Mac runs a turn: the engine of build \(build, privacy: .public) waits")
        guard waitingSwap == nil else { return }
        let retry = config.swapRetry
        waitingSwap = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(retry))
                guard let self else { return }
                if await self.retrySwap(service, build: build) { return }
            }
        }
    }

    /// One more try of the swap that waits. True when nothing waits any more.
    private func retrySwap(_ service: LocalService, build: String) async -> Bool {
        // A start on its way: the next round looks again.
        guard starting == nil, let record = currentRecord else { return false }
        let running = serviceRuns(service)
        switch swapDecision(bundled: build, running: running) {
        case .wait:
            return false
        case .keep:
            waitingSwap = nil
            return true
        case .swap:
            break
        }
        // As a start: one that comes during the swap waits for its end.
        let task = Task { () async throws -> HostRecord in
            try await self.runService(service, build: build, decision: .swap, running: running)
            return record
        }
        starting = task
        defer {
            starting = nil
            waitingSwap = nil
        }
        do {
            _ = try await task.value
            logger.info("the engine of build \(build, privacy: .public) runs, after the turns of This Mac")
        } catch {
            logger.error("the swap after the turns failed: \(String(describing: error), privacy: .public)")
        }
        return true
    }

    /// Puts the programs of this app at their fixed place under `bin`, by
    /// rename: a program that runs keeps its old file. An engine of another
    /// build that answers is kept as `.prev` (CONTRACTS-8.md 5.6): a first
    /// install keeps nothing. Returns true when it was kept.
    private func putInPlace(_ bin: URL) throws -> Bool {
        let names = ["bastiond", "bastion"]
        let keep = !installedBuild().isEmpty && FileManager.default.isExecutableFile(atPath: bin.appendingPathComponent("bastion").path)
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        // Both copies first, so that a failed copy changes nothing.
        for (source, name) in zip([config.enginePath, config.toolPath], names) {
            let new = bin.appendingPathComponent("\(name).new")
            try? FileManager.default.removeItem(at: new)
            try FileManager.default.copyItem(at: source, to: new)
        }
        for name in names {
            let current = bin.appendingPathComponent(name)
            if keep {
                // A second name of the same file: the fixed path is never
                // missing, and the engine of before is kept as it ran.
                let prev = bin.appendingPathComponent("\(name).prev")
                try? FileManager.default.removeItem(at: prev)
                try FileManager.default.linkItem(at: current, to: prev)
            }
            guard rename(bin.appendingPathComponent("\(name).new").path, current.path) == 0 else {
                throw LocalEngineError.didNotStart("the program \(name) could not be put in place: \(String(cString: strerror(errno)))")
            }
        }
        return keep
    }

    /// The two `.prev` programs go back to their fixed place (6.3).
    private func putBack(_ bin: URL) throws {
        for name in ["bastiond", "bastion"] {
            let prev = bin.appendingPathComponent("\(name).prev")
            guard rename(prev.path, bin.appendingPathComponent(name).path) == 0 else {
                throw LocalEngineError.didNotStart("the program \(name).prev could not go back: \(String(cString: strerror(errno)))")
            }
        }
    }

    /// Stops the engine's job and loads it again. The Keeper is not touched.
    private func restartEngine(_ service: LocalService) async throws {
        await LocalService.remove(service.engineLabel)
        let started = LocalService.launchctl(["bootstrap", LocalService.domain, service.enginePlist().path])
        guard started.status == 0 else { throw LocalEngineError.didNotStart("the engine did not start: \(started.error)") }
    }

    /// True when the socket answers within `Limits.handshakeTimeout`.
    private func engineAnswers() async -> Bool {
        let deadline = Date().addingTimeInterval(Limits.handshakeTimeout)
        while Date() < deadline {
            if socketReachable(config.socketPath) { return true }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return false
    }

    /// Stops the engine: SIGTERM, and SIGKILL after `Limits.engineStopWait`.
    /// Returns when the process is gone.
    public func stop() async {
        // A service lives on after the app: that is its point.
        if config.effectiveService != nil { return }
        _ = await terminateEngine()
    }

    /// Stops the service and removes its two LaunchAgent files. Every
    /// terminal of this engine ends. For tests, and for "remove Bastion".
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

    /// The second line of `bastion token new`: "token <token>".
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
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let capacity = MemoryLayout.size(ofValue: address.sun_path)
        guard path.utf8.count < capacity else { return false }
        withUnsafeMutablePointer(to: &address.sun_path) { pointer in
            pointer.withMemoryRebound(to: CChar.self, capacity: capacity) { chars in
                // The string and its NUL only: `source` holds no more than that.
                path.withCString { source in chars.update(from: source, count: path.utf8.count + 1) }
            }
        }
        let result = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { socketAddress in
                connect(fd, socketAddress, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        return result == 0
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
