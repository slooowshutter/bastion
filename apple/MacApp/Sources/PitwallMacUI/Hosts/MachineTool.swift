import Foundation
import PitwallKit
import os

// Card A808. The tool `pitwall machine` run as a child process of the Mac
// app (CONTRACTS-8.md 4.1, 4.5, 5.5, D2). The install logic is in the tool,
// in one place; the app only starts it, reads its lines with
// `MachineLines.parse` (card A801), and shows them (card A802). `Process`
// lives here, not in PitwallKit, which builds for iOS too.
//
// The standard output of the tool carries the `credential` line of an
// install, whose token is a secret (5.2): this file never logs a line of
// the standard output, never a token, never the text of a line that does
// not read. The standard error of the tool is the log of the tool: it goes
// to the log of the app.

/// One run of `pitwall machine` that the app makes. Test options (4.1 rule
/// 7) are for tests and `deploy-host.sh`: the app never passes them.
public enum MachineCommand: Hashable, Sendable {
    /// `pitwall machine probe <sshName> [--update]`.
    case probe(sshName: String, update: Bool)
    /// `pitwall machine install <sshName> [--update] [--device-name <name>]`.
    /// A machine that has a record already gets `--update` and no device
    /// name (5.5).
    case install(sshName: String, update: Bool, deviceName: String?)
    /// `pitwall machine remove <sshName>`.
    case remove(sshName: String)

    /// The arguments of the tool, in this order: `machine`, the verb, the
    /// SSH name, then `--update` when asked, then `--device-name` and the
    /// name when given. Each value is one argument: no shell reads them.
    public var arguments: [String] {
        switch self {
        case .probe(let sshName, let update):
            return ["machine", "probe", sshName] + (update ? ["--update"] : [])
        case .install(let sshName, let update, let deviceName):
            var arguments = ["machine", "install", sshName]
            if update { arguments.append("--update") }
            if let deviceName { arguments += ["--device-name", deviceName] }
            return arguments
        case .remove(let sshName):
            return ["machine", "remove", sshName]
        }
    }
}

public enum MachineToolError: Error, Equatable, Sendable {
    /// The program did not start (it is not there, or not a program): the
    /// cause as the system gave it.
    case cannotStart(String)
    /// The tool ended with a status that is not 0: the probe was not ready,
    /// or a step failed (4.5). Its lines came before this.
    case exited(status: Int32)
}

/// Runs the tool. A value is cheap; it holds no process between two runs.
public final class MachineTool: Sendable {
    /// The program `pitwall` of the app bundle (`Contents/Helpers/pitwall`,
    /// `AppConfig.toolPath`), or a script in a test.
    public let program: URL
    private let log: @Sendable (String) -> Void

    /// `log` gets the lines of the standard error of the tool, one at a
    /// time, and one line of this file for a start, an end with its status,
    /// and each line of the standard output that does not read (its length
    /// only). Never a line of the standard output itself.
    public init(program: URL, log: @escaping @Sendable (String) -> Void = { MachineTool.systemLog($0) }) {
        self.program = program
        self.log = log
    }

    /// Starts `program` with `command.arguments`, with no standard input
    /// (`/dev/null`) and the environment of the app, and gives each line of
    /// its standard output, read with `MachineLines.parse`, in order, as
    /// soon as it is whole. A line that does not read is left out (and
    /// logged by its length). The stream ends after the last line: with no
    /// error for the status 0, with `MachineToolError.exited(status:)` for
    /// another status, and with `.cannotStart` when the program does not
    /// start. Cancelling the task that reads the stream ends the process
    /// (`terminate`) and the stream.
    public func run(_ command: MachineCommand) -> AsyncThrowingStream<MachineLine, any Error> {
        let program = self.program
        let log = self.log
        return AsyncThrowingStream { continuation in
            let run = MachineRun(continuation: continuation, log: log)
            continuation.onTermination = { @Sendable reason in
                if case .cancelled = reason { run.cancel() }
            }
            run.start(program: program, arguments: command.arguments)
        }
    }

    /// The log of the app for the tool: `os.Logger` with the subsystem of
    /// the app and the category "machine", each text `.public` (it holds no
    /// secret: see `init`).
    public static func systemLog(_ text: String) {
        Logger(subsystem: "pitwall", category: "machine").log("\(text, privacy: .public)")
    }
}

/// The most that the runner holds of one line: the engine's
/// TOOL_OUTPUT_MAX_BYTES. The lead moves it to Limits.swift.
private let machineOutputMaxBytes = 65_536

/// The bytes of one pipe that wait for their line end.
private struct PendingLine {
    var data = Data()
    /// The line over the cap: its rest is dropped up to its line end.
    var skipping = false
}

/// One process and its two pipes. The handlers of the pipes run on system
/// queues, so the state is behind a lock; lines are yielded under the lock,
/// which keeps their order. `Process` and `FileHandle` never leave this type.
private final class MachineRun: Sendable {
    private struct State {
        var process: Process?
        var out = PendingLine()
        var err = PendingLine()
        var openPipes = 2
        var status: Int32?
        var finished = false
    }

    private let state = OSAllocatedUnfairLock(initialState: State())
    private let continuation: AsyncThrowingStream<MachineLine, any Error>.Continuation
    private let log: @Sendable (String) -> Void

    init(continuation: AsyncThrowingStream<MachineLine, any Error>.Continuation, log: @escaping @Sendable (String) -> Void) {
        self.continuation = continuation
        self.log = log
    }

    func start(program: URL, arguments: [String]) {
        let process = Process()
        process.executableURL = program
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe
        process.terminationHandler = { [self] finished in
            let status = finished.terminationStatus
            state.withLock { $0.status = status }
            finishIfDone()
        }
        outPipe.fileHandleForReading.readabilityHandler = { [self] handle in
            read(handle, isOut: true)
        }
        errPipe.fileHandleForReading.readabilityHandler = { [self] handle in
            read(handle, isOut: false)
        }
        // Held before `run`, so a cancel that comes at once finds it.
        state.withLock { $0.process = process }
        do {
            try process.run()
        } catch {
            outPipe.fileHandleForReading.readabilityHandler = nil
            errPipe.fileHandleForReading.readabilityHandler = nil
            for handle in [outPipe.fileHandleForReading, errPipe.fileHandleForReading, outPipe.fileHandleForWriting, errPipe.fileHandleForWriting] {
                closeHandle(handle)
            }
            let text = String(describing: error)
            log("machine tool did not start: \(text)")
            let already = state.withLock { state -> Bool in
                let was = state.finished
                state.finished = true
                state.process = nil
                return was
            }
            if !already { continuation.finish(throwing: MachineToolError.cannotStart(text)) }
            return
        }
        log("machine tool started: \(arguments.first ?? "") \(arguments.dropFirst().first ?? "")")
        // The parent's copies of the write ends must close, or no EOF comes.
        closeHandle(outPipe.fileHandleForWriting)
        closeHandle(errPipe.fileHandleForWriting)
    }

    private func closeHandle(_ handle: FileHandle) {
        do { try handle.close() } catch { log("machine tool: close failed: \(error)") }
    }

    func cancel() {
        let process = state.withLock { state -> Process? in
            state.finished = true
            return state.process
        }
        if let process, process.isRunning { process.terminate() }
        log("machine tool cancelled")
    }

    private func read(_ handle: FileHandle, isOut: Bool) {
        let data = handle.availableData
        state.withLock { state in
            if state.finished {
                handle.readabilityHandler = nil
                return
            }
            if data.isEmpty {
                handle.readabilityHandler = nil
                // The last line may have no line end.
                if isOut {
                    if !state.out.skipping { emitOut(state.out.data) }
                    state.out = PendingLine()
                } else {
                    emitErr(state.err.data)
                    state.err = PendingLine()
                }
                state.openPipes -= 1
                return
            }
            if isOut {
                feed(data, into: &state.out, keepLast: false, emit: emitOut)
            } else {
                feed(data, into: &state.err, keepLast: true, emit: emitErr)
            }
        }
        if data.isEmpty { finishIfDone() }
    }

    /// Cuts `chunk` at its line ends, scanning only the new bytes. A line
    /// over the cap is dropped whole (standard output, one log line) or
    /// kept as its last bytes (standard error): memory stays bounded.
    private func feed(_ chunk: Data, into pending: inout PendingLine, keepLast: Bool, emit: (Data) -> Void) {
        var position = chunk.startIndex
        while position < chunk.endIndex {
            let newline = chunk[position...].firstIndex(of: 0x0A)
            let piece = chunk[position..<(newline ?? chunk.endIndex)]
            if keepLast {
                pending.data.append(piece)
                if pending.data.count > machineOutputMaxBytes { pending.data = pending.data.suffix(machineOutputMaxBytes) }
            } else if !pending.skipping {
                if pending.data.count + piece.count > machineOutputMaxBytes {
                    pending.skipping = true
                    pending.data = Data()
                    log("machine tool: a line over \(machineOutputMaxBytes) bytes is dropped")
                } else {
                    pending.data.append(piece)
                }
            }
            guard let newline else { return }
            if !pending.skipping { emit(pending.data) }
            pending = PendingLine()
            position = chunk.index(after: newline)
        }
    }

    /// Standard output: parse; never log the text, only the length.
    private func emitOut(_ bytes: Data) {
        if bytes.isEmpty { return }
        guard let text = String(data: bytes, encoding: .utf8), let line = MachineLines.parse(text) else {
            log("machine tool: a line that does not read, \(bytes.count) bytes")
            return
        }
        continuation.yield(line)
    }

    private func emitErr(_ bytes: Data) {
        if bytes.isEmpty { return }
        log(String(decoding: bytes, as: UTF8.self))
    }

    /// The stream ends after the last line and after the process ended.
    private func finishIfDone() {
        let status = state.withLock { state -> Int32?? in
            guard !state.finished, state.openPipes == 0, let status = state.status else { return nil }
            state.finished = true
            state.process = nil
            return .some(status)
        }
        guard let status = status, let code = status else { return }
        log("machine tool ended with status \(code)")
        if code == 0 {
            continuation.finish()
        } else {
            continuation.finish(throwing: MachineToolError.exited(status: code))
        }
    }
}
