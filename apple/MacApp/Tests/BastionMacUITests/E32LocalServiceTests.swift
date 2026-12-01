import Foundation
import BastionKit
import Testing

@testable import BastionMacUI

// Tests of card E32 (lead): the Local engine as a background service with
// its Keeper. The tests with launchd load real LaunchAgents under labels that
// end in `.test`, on a root in /tmp, and remove both at the end. They run
// only with BASTION_E32_LAUNCHD=1: a builder in the sandbox and the gate
// have no launchd of their own.

private final class MemoryTokens: TokenStore, @unchecked Sendable {
    private let lock = NSLock()
    private var tokens: [String: String] = [:]
    func token(forHost hostID: String) throws -> String? { lock.withLock { tokens[hostID] } }
    func setToken(_ token: String?, forHost hostID: String) throws { lock.withLock { tokens[hostID] = token } }
}

private func run(_ program: String, _ arguments: [String]) throws -> (status: Int32, output: String) {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: program)
    process.arguments = arguments
    let out = Pipe()
    process.standardOutput = out
    process.standardError = FileHandle.standardError
    try process.run()
    let data = out.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return (process.terminationStatus, String(decoding: data, as: UTF8.self))
}

@Test func e32_theLaunchAgentFileIsAValidPropertyList() throws {
    let text = LocalService.plistText(
        label: "com.marclamy.bastion.local", program: "/Users/a & b/Library/Application Support/Bastion/local/bin/bastiond",
        arguments: ["--role", "local", "--root", "/Users/a & b/Library/Application Support/Bastion/local"], alwaysAlive: false, logFolder: "/tmp/<logs>")
    let plist = try #require(try PropertyListSerialization.propertyList(from: Data(text.utf8), format: nil) as? [String: Any])
    #expect(plist["Label"] as? String == "com.marclamy.bastion.local")
    #expect(
        plist["ProgramArguments"] as? [String] == [
            "/Users/a & b/Library/Application Support/Bastion/local/bin/bastiond", "--role", "local", "--root", "/Users/a & b/Library/Application Support/Bastion/local",
        ])
    // The engine starts again only after a failure. The Keeper always.
    #expect((plist["KeepAlive"] as? [String: Any])?["SuccessfulExit"] as? Bool == false)
    #expect(plist["AbandonProcessGroup"] as? Bool == true && plist["ProcessType"] as? String == "Interactive")
    #expect(plist["StandardErrorPath"] as? String == "/tmp/<logs>/com.marclamy.bastion.local.err.log")
    let keeper = LocalService.plistText(label: "k", program: "/p", arguments: ["--role", "keeper"], alwaysAlive: true, logFolder: "/tmp")
    let keeperPlist = try #require(try PropertyListSerialization.propertyList(from: Data(keeper.utf8), format: nil) as? [String: Any])
    #expect(keeperPlist["KeepAlive"] as? Bool == true)
}

@Test func e32_onlyTheStandardRootIsAService() {
    let bin = URL(fileURLWithPath: "/nowhere")
    let standard = LocalEngineConfig(enginePath: bin, toolPath: bin, root: LocalService.standardRoot)
    #expect(standard.effectiveService == LocalService.standard)
    // A try (`--root`) and every test: a child of the app, as before.
    #expect(LocalEngineConfig(enginePath: bin, toolPath: bin, root: URL(fileURLWithPath: "/tmp/pw-try")).effectiveService == nil)
    let named = LocalService(engineLabel: "a.test", keeperLabel: "b.test", agentsFolder: URL(fileURLWithPath: "/tmp/agents"))
    #expect(LocalEngineConfig(enginePath: bin, toolPath: bin, root: URL(fileURLWithPath: "/tmp/pw-try"), service: named).effectiveService == named)
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["BASTION_E32_LAUNCHD"] == "1"))
func e32_theTerminalsOfTheLocalEngineLiveThroughAQuitAndAnUpdateOfTheApp() async throws {
    let bin = repoRoot.appendingPathComponent("engine/target/debug")
    let engineProgram = bin.appendingPathComponent("bastiond")
    let tool = bin.appendingPathComponent("bastion").path
    let tag = UUID().uuidString.prefix(8).lowercased()
    let root = URL(fileURLWithPath: "/tmp/pw-e32-\(tag)")
    let service = LocalService(
        engineLabel: "com.marclamy.bastion.e32-\(tag).test", keeperLabel: "com.marclamy.bastion.e32-\(tag)-keeper.test",
        agentsFolder: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/LaunchAgents"))
    let config = LocalEngineConfig(enginePath: engineProgram, toolPath: URL(fileURLWithPath: tool), root: root, service: service)
    let tokens = MemoryTokens()
    let first = LocalEngine(config: config, tokens: tokens)
    var shell: pid_t = 0
    do {
        // The first start of the app: both jobs are loaded, the engine answers.
        let record = try await first.start(record: nil)
        #expect(await first.isRunning)
        #expect(LocalService.isLoaded(service.engineLabel) && LocalService.isLoaded(service.keeperLabel))
        let installed = root.appendingPathComponent("bin/bastiond").path
        #expect(FileManager.default.isExecutableFile(atPath: installed), "the engine runs from its fixed place under the root")

        let opened = try run(tool, ["--root", root.path, "term", "open", "--folder", "/tmp"])
        #expect(opened.status == 0)
        let terminal = opened.output.trimmingCharacters(in: .whitespacesAndNewlines)
        #expect(try run(tool, ["--root", root.path, "term", "input", terminal, "MARK=kept; echo $$ > \(root.path)/shell.pid"]).status == 0)
        for _ in 0..<100 where !FileManager.default.fileExists(atPath: root.appendingPathComponent("shell.pid").path) {
            try await Task.sleep(for: .milliseconds(50))
        }
        shell = pid_t(try String(contentsOf: root.appendingPathComponent("shell.pid"), encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
        #expect(shell > 0 && kill(shell, 0) == 0)

        // The app quits: the engine and the shell live on.
        await first.stop()
        #expect(LocalService.isLoaded(service.engineLabel) && kill(shell, 0) == 0, "a quit of the app ended the engine or the shell")

        // The app starts again: the same engine, the same terminal.
        let second = LocalEngine(config: config, tokens: tokens)
        let again = try await second.start(record: record)
        #expect(again.id == record.id)
        #expect(try run(tool, ["--root", root.path, "term", "list"]).output.contains(terminal))

        // An update of the app: its engine has another build. Here that is a
        // script that says another build and then runs the real engine.
        let wrapper = root.appendingPathComponent("newer-bastiond")
        try "#!/bin/sh\nif [ \"$1\" = \"--build\" ]; then echo newer-build; exit 0; fi\nexec \"\(engineProgram.path)\" \"$@\"\n".write(to: wrapper, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: wrapper.path)
        let updated = LocalEngine(config: LocalEngineConfig(enginePath: wrapper, toolPath: URL(fileURLWithPath: tool), root: root, service: service), tokens: tokens)
        _ = try await updated.start(record: record)
        #expect(try run(installed, ["--build"]).output.trimmingCharacters(in: .whitespacesAndNewlines) == "newer-build", "the engine of the new app is in place")
        #expect(kill(shell, 0) == 0, "the update of the engine ended the shell")
        // The same shell answers through the new engine: its variable is still there.
        #expect(try run(tool, ["--root", root.path, "term", "input", terminal, "echo after-$MARK > \(root.path)/after.out"]).status == 0)
        for _ in 0..<100 where !FileManager.default.fileExists(atPath: root.appendingPathComponent("after.out").path) {
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(try String(contentsOf: root.appendingPathComponent("after.out"), encoding: .utf8) == "after-kept\n")
    } catch {
        Issue.record("\(error)")
    }
    // Nothing of the test stays: the jobs, their files, the shell, the root.
    await first.removeService()
    if shell > 0 { kill(shell, SIGKILL) }
    #expect(!LocalService.isLoaded(service.engineLabel) && !LocalService.isLoaded(service.keeperLabel))
    #expect(!FileManager.default.fileExists(atPath: service.enginePlist().path))
    try? FileManager.default.removeItem(at: root)
}

/// Found by the checker of part 2: after the engine refused the token, the
/// app removes it and starts Local again. A service still runs then, and the
/// start returned before the step that makes a token, so Local stayed dead.
/// With launchd only, as the test above: there is no seam under `launchctl`.
@Test(.enabled(if: ProcessInfo.processInfo.environment["BASTION_E32_LAUNCHD"] == "1"))
func e32_aServiceThatRunsStillGetsANewTokenWhenItsTokenIsGone() async throws {
    let bin = repoRoot.appendingPathComponent("engine/target/debug")
    let tag = UUID().uuidString.prefix(8).lowercased()
    let root = URL(fileURLWithPath: "/tmp/pw-e32-\(tag)")
    let service = LocalService(
        engineLabel: "com.marclamy.bastion.e32-\(tag).test", keeperLabel: "com.marclamy.bastion.e32-\(tag)-keeper.test",
        agentsFolder: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/LaunchAgents"))
    let config = LocalEngineConfig(enginePath: bin.appendingPathComponent("bastiond"), toolPath: bin.appendingPathComponent("bastion"), root: root, service: service)
    let tokens = MemoryTokens()
    let engine = LocalEngine(config: config, tokens: tokens)
    do {
        let record = try await engine.start(record: nil)
        let first = try #require(try tokens.token(forHost: record.id))
        // What `AppModel.rejected` does.
        try tokens.setToken(nil, forHost: record.id)
        await engine.stop()
        let again = try await engine.start(record: record)
        #expect(again.id == record.id)
        let second = try #require(try tokens.token(forHost: record.id), "the start made no new token")
        #expect(second != first)
    } catch {
        Issue.record("\(error)")
    }
    await engine.removeService()
    #expect(!LocalService.isLoaded(service.engineLabel) && !LocalService.isLoaded(service.keeperLabel))
    try? FileManager.default.removeItem(at: root)
}
