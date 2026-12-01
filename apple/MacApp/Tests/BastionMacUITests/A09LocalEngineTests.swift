import Darwin
import Foundation
import BastionKit
import Testing

@testable import BastionMacUI

// Tests of the Local engine as the app runs it, against the real programs:
// the wait for its planned stop (`ENGINE_STOP_WAIT`, CONTRACTS.md section 5)
// and a start on a root where another engine answers. They need the two
// engine programs: `cargo build` in `engine/`.

/// A token store in memory, so that a test never touches the Keychain.
private final class MemoryTokens: TokenStore, @unchecked Sendable {
    private let lock = NSLock()
    private var tokens: [String: String] = [:]

    func token(forHost hostID: String) throws -> String? {
        lock.withLock { tokens[hostID] }
    }

    func setToken(_ token: String?, forHost hostID: String) throws {
        lock.withLock { tokens[hostID] = token }
    }
}

private func engineConfig() throws -> LocalEngineConfig {
    let bin = repoRoot.appendingPathComponent("engine/target/debug")
    let engine = bin.appendingPathComponent("bastiond")
    let tool = bin.appendingPathComponent("bastion")
    try #require(FileManager.default.isExecutableFile(atPath: engine.path), "\(engine.path) is missing. Run `cargo build` in engine/ first")
    try #require(FileManager.default.isExecutableFile(atPath: tool.path), "\(tool.path) is missing. Run `cargo build` in engine/ first")
    // A short root: the path of a Unix socket is at most 103 bytes.
    let root = URL(fileURLWithPath: "/tmp/pw-\(UUID().uuidString.prefix(8))")
    // The terminals of the tests run a plain shell, not the login shell of the person.
    setenv("SHELL", "/bin/sh", 1)
    return LocalEngineConfig(enginePath: engine, toolPath: tool, root: root)
}

/// Runs a program to its end. Returns its status and what it printed.
private func run(_ program: String, _ arguments: [String]) throws -> (status: Int32, output: String) {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: program)
    process.arguments = arguments
    let out = Pipe()
    process.standardOutput = out
    // What the program says on stderr goes to the output of the test run:
    // when a tool fails here, its reason must be seen.
    process.standardError = FileHandle.standardError
    try process.run()
    let data = out.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return (process.terminationStatus, String(decoding: data, as: UTF8.self))
}

/// Waits until `condition` holds. Records an issue after `seconds` and goes on.
private func eventually(_ what: String, seconds: Double = 20, _ condition: () -> Bool) async -> Bool {
    let deadline = ContinuousClock.now + .seconds(seconds)
    while !condition() {
        guard ContinuousClock.now < deadline else {
            Issue.record("not in \(seconds) seconds: \(what)")
            return false
        }
        try? await Task.sleep(for: .milliseconds(20))
    }
    return true
}

/// A connected Unix socket, or -1.
private func connectSocket(_ path: String) -> Int32 {
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else { return -1 }
    var address = sockaddr_un()
    address.sun_family = sa_family_t(AF_UNIX)
    let capacity = MemoryLayout.size(ofValue: address.sun_path)
    withUnsafeMutableBytes(of: &address.sun_path) { raw in
        for (index, byte) in path.utf8.prefix(capacity - 1).enumerated() { raw[index] = byte }
    }
    let result = withUnsafePointer(to: &address) { pointer in
        pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
    }
    if result != 0 {
        close(fd)
        return -1
    }
    return fd
}

private func processRuns(_ pid: pid_t) -> Bool {
    kill(pid, 0) == 0
}

@Test func a09_thePlannedStopOfTheLocalEngineGetsTheTimeThatItNeeds() async throws {
    let config = try engineConfig()
    let pidFile = config.root.appendingPathComponent("stubborn.pid")
    var stubborn: pid_t = 0
    defer {
        // Whatever the test found: nothing of it lives on.
        if stubborn > 0 { kill(stubborn, SIGKILL) }
        _ = try? run("/usr/bin/pkill", ["-KILL", "-f", "bastiond --role local --with-parent --root \(config.root.path)"])
        try? FileManager.default.removeItem(at: config.root)
    }
    let engine = LocalEngine(config: config, tokens: MemoryTokens())
    _ = try await engine.start(record: nil)

    // A terminal with a process that ignores INT, HUP and TERM. Only the
    // last step of the stop sequence (CONTRACTS.md section 7.2) ends it.
    let tool = config.toolPath.path
    let opened = try run(tool, ["--root", config.root.path, "term", "open", "--folder", "/tmp"])
    #expect(opened.status == 0)
    let terminalID = opened.output.trimmingCharacters(in: .whitespacesAndNewlines)
    let script = "perl -e '$SIG{INT}=$SIG{HUP}=$SIG{TERM}=\"IGNORE\"; open(F,\">\(pidFile.path)\"); print F \"$$\\n\"; close F; sleep 1000'"
    #expect(try run(tool, ["--root", config.root.path, "term", "input", terminalID, script]).status == 0)
    _ = await eventually("the process that ignores the signals wrote its ID") {
        (try? String(contentsOf: pidFile, encoding: .utf8))?.hasSuffix("\n") == true
    }
    stubborn = try #require(pid_t(try String(contentsOf: pidFile, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)))
    #expect(processRuns(stubborn))

    // A client that connected and says nothing. The engine waits for the
    // end of each connection, at most 2 seconds, before it stops the
    // terminals (CONTRACTS.md section 4.3).
    let silent = connectSocket(config.socketPath)
    try #require(silent >= 0, "the socket of the engine takes a connection")
    defer { close(silent) }
    // Time for the engine to take the connection.
    try await Task.sleep(for: .milliseconds(300))

    let start = ContinuousClock.now
    await engine.stop()
    let took = ContinuousClock.now - start

    #expect(await !engine.isRunning)
    // The old wait of the app was 5 seconds. This stop needs more, or the test shows nothing.
    #expect(took > .seconds(5), "the stop took \(took): this test needs a stop of more than 5 seconds")
    #expect(took < .seconds(Limits.engineStopWait), "the stop took \(took): the engine ended inside the wait of the app")
    // The engine ended by itself, at the end of its planned stop: it removed
    // its socket and wrote its last line. A killed engine does neither, and
    // the process that ignores the signals lives on.
    #expect(!FileManager.default.fileExists(atPath: config.socketPath), "the engine removed its socket")
    let log = (try? String(contentsOf: config.root.appendingPathComponent("state/bastiond.log"), encoding: .utf8)) ?? ""
    #expect(log.contains("the engine stopped"), "the engine reached the end of its planned stop")
    _ = await eventually("the process that ignores INT, HUP and TERM is gone", seconds: 2) { !processRuns(stubborn) }
}

/// The engines that run on a root, by their command line.
private func enginesOn(_ root: URL) -> Int {
    guard let found = try? run("/usr/bin/pgrep", ["-f", "bastiond --role local .*--root \(root.path)"]) else { return 0 }
    return found.output.split(separator: "\n").count
}

@Test func a09_aStartOnARootWhereAnotherEngineAnswersFailsWithTheCause() async throws {
    let config = try engineConfig()
    // Another engine holds the root, as the engine of a second app would.
    let other = Process()
    other.executableURL = config.enginePath
    other.arguments = ["--role", "local", "--root", config.root.path]
    other.standardOutput = FileHandle.nullDevice
    other.standardError = FileHandle.nullDevice
    try other.run()
    defer {
        other.terminate()
        other.waitUntilExit()
        _ = try? run("/usr/bin/pkill", ["-KILL", "-f", "bastiond --role local .*--root \(config.root.path)"])
        try? FileManager.default.removeItem(at: config.root)
    }
    _ = await eventually("the other engine listens") {
        let fd = connectSocket(config.socketPath)
        if fd >= 0 { close(fd) }
        return fd >= 0
    }

    let engine = LocalEngine(config: config, tokens: MemoryTokens())
    do {
        let record = try await engine.start(record: nil)
        Issue.record("start returned the record \(record.id): the socket of the other engine was taken for its own")
    } catch let error as LocalEngineError {
        guard case .didNotStart(let text) = error else {
            Issue.record("the wrong error: \(error)")
            return
        }
        #expect(text.contains("another engine"), "the error holds what the engine wrote: \(text)")
    }
    #expect(await !engine.isRunning, "the actor holds no process")
    #expect(other.isRunning, "the other engine goes on")
    #expect(enginesOn(config.root) == 1)

    // The other engine ends. Now the same actor starts its own.
    other.terminate()
    other.waitUntilExit()
    _ = try await engine.start(record: nil)
    #expect(await engine.isRunning)
    await engine.stop()
}

@Test func a09_twoStartsAtTheSameTimeStartOneEngine() async throws {
    let config = try engineConfig()
    defer {
        _ = try? run("/usr/bin/pkill", ["-KILL", "-f", "bastiond --role local .*--root \(config.root.path)"])
        try? FileManager.default.removeItem(at: config.root)
    }
    let engine = LocalEngine(config: config, tokens: MemoryTokens())
    async let first = engine.start(record: nil)
    async let second = engine.start(record: nil)
    let records = try await [first, second]
    #expect(records[0].id == records[1].id, "both calls got the record of the one engine")
    #expect(await engine.isRunning, "the actor holds the engine that runs")
    #expect(enginesOn(config.root) == 1)
    await engine.stop()
    _ = await eventually("no engine is left on the root", seconds: 5) { enginesOn(config.root) == 0 }
}
