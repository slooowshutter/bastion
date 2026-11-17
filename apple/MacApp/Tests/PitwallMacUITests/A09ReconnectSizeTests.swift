import AppKit
import Foundation
import PitwallKit
import Testing

@testable import PitwallMacUI

// Test of the rule "The size after a reconnect" (CONTRACTS.md section 12),
// against a real Local engine. It needs the two engine programs: `cargo
// build` in `engine/`.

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

private func appConfig() throws -> AppConfig {
    let bin = repoRoot.appendingPathComponent("engine/target/debug")
    let engine = bin.appendingPathComponent("pitwalld")
    let tool = bin.appendingPathComponent("pitwall")
    try #require(FileManager.default.isExecutableFile(atPath: engine.path), "\(engine.path) is missing. Run `cargo build` in engine/ first")
    try #require(FileManager.default.isExecutableFile(atPath: tool.path), "\(tool.path) is missing. Run `cargo build` in engine/ first")
    // A short root: the path of a Unix socket is at most 103 bytes.
    let root = URL(fileURLWithPath: "/tmp/pw-\(UUID().uuidString.prefix(8))")
    setenv("SHELL", "/bin/sh", 1)
    return AppConfig(enginePath: engine, toolPath: tool, hostsFile: root.appendingPathComponent("hosts.json"), localRoot: root)
}

/// Waits until `condition` holds. Records an issue after `seconds` and goes on.
@MainActor
private func eventually(_ what: @autoclosure () -> String, seconds: Double = 30, _ condition: @MainActor () -> Bool) async -> Bool {
    let deadline = ContinuousClock.now + .seconds(seconds)
    while !condition() {
        guard ContinuousClock.now < deadline else {
            Issue.record("not in \(seconds) seconds: \(what())")
            return false
        }
        try? await Task.sleep(for: .milliseconds(20))
    }
    return true
}

/// Runs a program to its end. Returns its status and what it printed.
private func run(_ program: String, _ arguments: [String]) throws -> (status: Int32, output: String) {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: program)
    process.arguments = arguments
    let out = Pipe()
    process.standardOutput = out
    process.standardError = FileHandle.nullDevice
    try process.run()
    let data = out.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return (process.terminationStatus, String(decoding: data, as: UTF8.self))
}

/// The size of the one terminal as the host has it: the third column of
/// `pitwall term list`, for example "80x24". Empty when the engine does not answer.
private func hostSize(_ config: AppConfig) -> String {
    guard let list = try? run(config.toolPath.path, ["--root", config.localRoot.path, "term", "list"]), list.status == 0 else { return "" }
    let columns = list.output.split(separator: " ", omittingEmptySubsequences: true)
    return columns.count >= 3 ? String(columns[2]) : ""
}

@MainActor
@Test func a09_aViewResizedWhileTheConnectionWasDownGivesItsSizeToTheHost() async throws {
    let config = try appConfig()
    defer { try? FileManager.default.removeItem(at: config.localRoot) }
    let engine = "pitwalld --role local --with-parent --root \(config.localRoot.path)"
    let app = AppModel(config: config, tokens: MemoryTokens(), dock: dockHost())
    try await app.start()
    let hostID = try #require(app.host.model.hosts.first?.id)
    let id = try await app.newTerminal(onHost: hostID, folder: "/tmp")
    _ = await eventually("the tab of the new terminal is live") { app.host.model.tabs.first?.status == .live }
    let surface = try #require(app.surface(of: id))
    surface.setFrameSize(NSSize(width: 900, height: 500))
    let before = "\(surface.cols)x\(surface.rows)"
    _ = await eventually("the host has the first size of the view, \(before): \(hostSize(config))") { hostSize(config) == before }

    // The engine freezes, as a Mac that sleeps or a network that is away.
    // The probe finds the dead socket, and the tab is paused.
    #expect(try run("/usr/bin/pkill", ["-STOP", "-f", engine]).status == 0, "the engine of this test was found and frozen")
    app.probeConnections()
    let paused = await eventually("the tab is paused while the engine is frozen") { app.host.model.tabs.first?.status == .paused }

    // The person makes the window smaller in that time.
    surface.setFrameSize(NSSize(width: 600, height: 300))
    let view = "\(surface.cols)x\(surface.rows)"
    #expect(view != before, "the view has a new size")

    #expect(try run("/usr/bin/pkill", ["-CONT", "-f", engine]).status == 0, "the engine of this test goes on")
    if paused {
        _ = await eventually("the tab is live again") { app.host.model.tabs.first?.status == .live }
        #expect("\(surface.cols)x\(surface.rows)" == view, "the view kept its size over the reconnect")
        _ = await eventually("the host has the size of the view, \(view): it has \(hostSize(config))", seconds: 10) { hostSize(config) == view }
    }
    await app.stop()
}
