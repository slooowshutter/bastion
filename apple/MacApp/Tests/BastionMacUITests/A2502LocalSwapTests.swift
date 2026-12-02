import Foundation
import BastionKit
import Testing

@testable import BastionMacUI

// Tests of card A2502 (CONTRACTS-25.md section 6): the swap of the Local
// engine waits for the turns of This Mac, keeps the engine of before, and puts
// it back when the new one does not answer. The tests with launchd load real
// LaunchAgents under labels that end in `.test`, on a root in /tmp, as the
// tests of E32 do, and remove both at the end. They run only with
// BASTION_E32_LAUNCHD=1: a builder in the sandbox and the gate have no
// launchd of their own.

private final class MemoryTokens: TokenStore, @unchecked Sendable {
    private let lock = NSLock()
    private var tokens: [String: String] = [:]
    func token(forHost hostID: String) throws -> String? { lock.withLock { tokens[hostID] } }
    func setToken(_ token: String?, forHost hostID: String) throws { lock.withLock { tokens[hostID] = token } }
}

private let withLaunchd = ProcessInfo.processInfo.environment["BASTION_E32_LAUNCHD"] == "1"
private let realEngine = repoRoot.appendingPathComponent("engine/target/debug/bastiond")
private let realTool = repoRoot.appendingPathComponent("engine/target/debug/bastion")

private func run(_ program: URL, _ arguments: [String]) throws -> (status: Int32, output: String) {
    let process = Process()
    process.executableURL = program
    process.arguments = arguments
    let out = Pipe()
    process.standardOutput = out
    process.standardError = FileHandle.standardError
    try process.run()
    let data = out.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return (process.terminationStatus, String(decoding: data, as: UTF8.self))
}

/// What `<program> --build` prints, without its line end.
private func buildOf(_ program: URL) throws -> String {
    try run(program, ["--build"]).output.trimmingCharacters(in: .whitespacesAndNewlines)
}

private func script(_ url: URL, _ text: String) throws -> URL {
    try text.write(to: url, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    return url
}

/// The engine of an update: it says `build`, and then runs the real engine.
/// Each run as the engine leaves a line in `<folder>/<build>.started`.
private func engineSaying(_ build: String, in folder: URL) throws -> URL {
    let started = folder.appendingPathComponent("\(build).started").path
    return try script(
        folder.appendingPathComponent("bastiond-\(build)"),
        "#!/bin/sh\nif [ \"$1\" = \"--build\" ]; then echo \(build); exit 0; fi\necho run >> \"\(started)\"\nexec \"\(realEngine.path)\" \"$@\"\n")
}

private func waitFor(seconds: Double, _ done: () async throws -> Bool) async rethrows {
    let deadline = Date().addingTimeInterval(seconds)
    while Date() < deadline {
        if try await done() { return }
        try? await Task.sleep(for: .milliseconds(100))
    }
}

/// A root in /tmp and the two jobs of its service, under labels of this test
/// only. Never the root or the jobs of the app that the owner runs.
private struct ServiceRoot {
    let root: URL
    let service: LocalService

    init() throws {
        try #require(FileManager.default.isExecutableFile(atPath: realEngine.path), "\(realEngine.path) is missing. Run `cargo build` in engine/ first")
        try #require(FileManager.default.isExecutableFile(atPath: realTool.path), "\(realTool.path) is missing. Run `cargo build` in engine/ first")
        let tag = UUID().uuidString.prefix(8).lowercased()
        root = URL(fileURLWithPath: "/tmp/pw-a2502-\(tag)")
        service = LocalService(
            engineLabel: "com.marclamy.bastion.a2502-\(tag).test", keeperLabel: "com.marclamy.bastion.a2502-\(tag)-keeper.test",
            agentsFolder: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/LaunchAgents"))
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    var installed: URL { root.appendingPathComponent("bin/bastiond") }

    func config(engine: URL, tool: URL, swapRetry: TimeInterval = Limits.localSwapRetry) -> LocalEngineConfig {
        LocalEngineConfig(enginePath: engine, toolPath: tool, root: root, service: service, swapRetry: swapRetry)
    }

    /// A terminal of this engine, and the process ID of its shell.
    func openShell() async throws -> (terminal: String, shell: pid_t) {
        let opened = try run(realTool, ["--root", root.path, "term", "open", "--folder", "/tmp"])
        try #require(opened.status == 0)
        let terminal = opened.output.trimmingCharacters(in: .whitespacesAndNewlines)
        let pidFile = root.appendingPathComponent("shell.pid")
        #expect(try run(realTool, ["--root", root.path, "term", "input", terminal, "MARK=kept; echo $$ > \(pidFile.path)"]).status == 0)
        await waitFor(seconds: 5) { FileManager.default.fileExists(atPath: pidFile.path) }
        let shell = pid_t(try String(contentsOf: pidFile, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
        try #require(shell > 0 && kill(shell, 0) == 0)
        return (terminal, shell)
    }

    /// Nothing of the test stays: the jobs, their files, the shell, the root.
    func clean(_ engine: LocalEngine, shell: pid_t) async {
        await engine.removeService()
        if shell > 0 { kill(shell, SIGKILL) }
        #expect(!LocalService.isLoaded(service.engineLabel) && !LocalService.isLoaded(service.keeperLabel))
        #expect(!FileManager.default.fileExists(atPath: service.enginePlist().path))
        try? FileManager.default.removeItem(at: root)
    }
}

@Test func a2502_theTurnsOfAList() {
    // The cases of `e2401_running_turns` in engine/cli/src/update.rs.
    #expect(LocalSwap.runningTurns("c1  running  a\nc2  idle  b\nc3  starting  c\n\nc4 failed\n") == 2)
    #expect(LocalSwap.runningTurns("") == 0)
    #expect(LocalSwap.runningTurns("c1  waiting  a\nc2  idle  b\nc3\nrunning\n") == 0)
    // A line as `bastion chat list` writes it.
    #expect(LocalSwap.runningTurns("c9  running           0 wait   1 to approve  web  Fix the bar\n") == 1)
}

@Test func a2502_theDecision() {
    #expect(LocalSwap.decide(installed: "b1", bundled: "b1", turns: 2) == .keep)
    #expect(LocalSwap.decide(installed: "b1", bundled: "b1", turns: nil) == .keep)
    #expect(LocalSwap.decide(installed: "b1", bundled: "b2", turns: 2) == .wait)
    #expect(LocalSwap.decide(installed: "b1", bundled: "b2", turns: 0) == .swap)
    // The list failed: the swap goes on (6.1).
    #expect(LocalSwap.decide(installed: "b1", bundled: "b2", turns: nil) == .swap)
    // A first install: nothing is there yet.
    #expect(LocalSwap.decide(installed: "", bundled: "b2", turns: 0) == .swap)
}

@Test(.enabled(if: withLaunchd))
func a2502_theSwapWaitsForATurnOfThisMac() async throws {
    let fixture = try ServiceRoot()
    let turns = fixture.root.appendingPathComponent("turns")
    // The installed tool: its `chat list` prints the file `turns`.
    let tool = try script(
        fixture.root.appendingPathComponent("bastion-turns"),
        "#!/bin/sh\nif [ \"$3\" = chat ] && [ \"$4\" = list ]; then cat \"\(turns.path)\" 2>/dev/null; exit 0; fi\nexec \"\(realTool.path)\" \"$@\"\n")
    let tokens = MemoryTokens()
    let first = LocalEngine(config: fixture.config(engine: realEngine, tool: tool), tokens: tokens)
    var shell: pid_t = 0
    do {
        let record = try await first.start(record: nil)
        let oldBuild = try buildOf(fixture.installed)
        let opened = try await fixture.openShell()
        shell = opened.shell
        try "c1 running x\n".write(to: turns, atomically: true, encoding: .utf8)

        // The app of an update starts while a chat of This Mac runs a turn.
        let newer = try engineSaying("newer-build", in: fixture.root)
        let updated = LocalEngine(config: fixture.config(engine: newer, tool: tool, swapRetry: 1), tokens: tokens)
        _ = try await updated.start(record: record)
        #expect(try buildOf(fixture.installed) == oldBuild, "the start replaced the engine while a turn ran")
        #expect(!FileManager.default.fileExists(atPath: fixture.root.appendingPathComponent("bin/bastiond.prev").path))
        #expect(await updated.isRunning)
        #expect(try run(realTool, ["--root", fixture.root.path, "term", "list"]).output.contains(opened.terminal))
        // Two tries later, the turn still runs: nothing changed.
        try await Task.sleep(for: .seconds(2.5))
        #expect(try buildOf(fixture.installed) == oldBuild, "a try replaced the engine while a turn ran")
        #expect(!FileManager.default.fileExists(atPath: fixture.root.appendingPathComponent("newer-build.started").path))

        // The turn ends: the next try swaps.
        try "".write(to: turns, atomically: true, encoding: .utf8)
        let started = fixture.root.appendingPathComponent("newer-build.started")
        await waitFor(seconds: 30) { FileManager.default.fileExists(atPath: started.path) }
        #expect(try buildOf(fixture.installed) == "newer-build", "the swap did not happen after the turn")
        // The old engine left before the new one was loaded: an answer is the new engine's.
        await waitFor(seconds: Limits.handshakeTimeout + 5) { await updated.isRunning }
        #expect(await updated.isRunning)
        #expect(await updated.failedBuild == nil)
        #expect(kill(shell, 0) == 0, "the swap ended the shell")
        // The same shell answers through the new engine: its variable is still there.
        let after = fixture.root.appendingPathComponent("after.out")
        #expect(try run(realTool, ["--root", fixture.root.path, "term", "input", opened.terminal, "echo after-$MARK > \(after.path)"]).status == 0)
        await waitFor(seconds: 5) { FileManager.default.fileExists(atPath: after.path) }
        #expect(try String(contentsOf: after, encoding: .utf8) == "after-kept\n")
    } catch {
        Issue.record("\(error)")
    }
    await fixture.clean(first, shell: shell)
}

@Test(.enabled(if: withLaunchd))
func a2502_theEngineOfBeforeIsKept() async throws {
    let fixture = try ServiceRoot()
    let tokens = MemoryTokens()
    let first = LocalEngine(config: fixture.config(engine: realEngine, tool: realTool), tokens: tokens)
    do {
        let record = try await first.start(record: nil)
        let bin = fixture.root.appendingPathComponent("bin")
        // A first install keeps nothing.
        #expect(!FileManager.default.fileExists(atPath: bin.appendingPathComponent("bastiond.prev").path))
        let oldBuild = try buildOf(fixture.installed)

        let updated = LocalEngine(config: fixture.config(engine: try engineSaying("newer-build", in: fixture.root), tool: realTool), tokens: tokens)
        _ = try await updated.start(record: record)
        #expect(try buildOf(fixture.installed) == "newer-build")
        #expect(try buildOf(bin.appendingPathComponent("bastiond.prev")) == oldBuild, "the engine of before is not kept")
        #expect(FileManager.default.isExecutableFile(atPath: bin.appendingPathComponent("bastion.prev").path))
        #expect(await updated.isRunning)
        #expect(await updated.failedBuild == nil)
    } catch {
        Issue.record("\(error)")
    }
    await fixture.clean(first, shell: 0)
}

@Test(.enabled(if: withLaunchd))
func a2502_theEngineOfBeforeComesBack() async throws {
    let fixture = try ServiceRoot()
    let tokens = MemoryTokens()
    let first = LocalEngine(config: fixture.config(engine: realEngine, tool: realTool), tokens: tokens)
    var shell: pid_t = 0
    do {
        let record = try await first.start(record: nil)
        let oldBuild = try buildOf(fixture.installed)
        let opened = try await fixture.openShell()
        shell = opened.shell

        // The engine of the update ends at once.
        let broken = try script(
            fixture.root.appendingPathComponent("bastiond-broken"), "#!/bin/sh\nif [ \"$1\" = \"--build\" ]; then echo broken-build; exit 0; fi\nexit 1\n")
        let updated = LocalEngine(config: fixture.config(engine: broken, tool: realTool), tokens: tokens)
        let again = try await updated.start(record: record)
        #expect(again.id == record.id)
        #expect(try buildOf(fixture.installed) == oldBuild, "the engine of before did not come back")
        #expect(await updated.isRunning)
        #expect(await updated.failedBuild == "broken-build")
        // The Keeper was not touched: the terminal is still there.
        #expect(kill(shell, 0) == 0)
        #expect(try run(realTool, ["--root", fixture.root.path, "term", "list"]).output.contains(opened.terminal))
    } catch {
        Issue.record("\(error)")
    }
    await fixture.clean(first, shell: shell)
}

@Test func a2502_aTryIsNotAService() async throws {
    try #require(FileManager.default.isExecutableFile(atPath: realEngine.path), "\(realEngine.path) is missing. Run `cargo build` in engine/ first")
    let root = URL(fileURLWithPath: "/tmp/pw-a2502t-\(UUID().uuidString.prefix(8).lowercased())")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    // The tool writes down each call, so a `chat list` would show.
    let calls = root.appendingPathComponent("calls")
    let tool = try script(root.appendingPathComponent("bastion-calls"), "#!/bin/sh\necho \"$*\" >> \"\(calls.path)\"\nexec \"\(realTool.path)\" \"$@\"\n")
    // A try of an app whose engine has another build than anything there.
    let config = LocalEngineConfig(enginePath: try engineSaying("newer-build", in: root), toolPath: tool, root: root, swapRetry: 1)
    #expect(config.effectiveService == nil)
    let engine = LocalEngine(config: config, tokens: MemoryTokens())
    _ = try await engine.start(record: nil)
    #expect(await engine.isRunning, "a try runs its engine as a child of the app")
    try await Task.sleep(for: .seconds(1.5))
    #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("bin").path), "a try installed programs")
    let written = try String(contentsOf: calls, encoding: .utf8)
    #expect(written.contains("token new"))
    #expect(!written.contains("chat list"), "a try counted turns")
    #expect(await engine.failedBuild == nil)
    await engine.stop()
    #expect(await !engine.isRunning)
}
