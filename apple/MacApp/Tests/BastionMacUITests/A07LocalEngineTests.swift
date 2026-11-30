import Foundation
import BastionKit
import Testing

@testable import BastionMacUI

// Acceptance tests of card A7, the part in MacApp: the Local engine as a
// child process. They need the two engine programs: `cargo build` in
// `engine/` makes them. A7 needs E11 and A4.

/// A token store in memory, so that a test never touches the Keychain.
private final class MemoryTokens: TokenStore, @unchecked Sendable {
    private let lock = NSLock()
    private var tokens: [String: String] = [:]
    private(set) var writes = 0

    func token(forHost hostID: String) throws -> String? {
        lock.withLock { tokens[hostID] }
    }

    func setToken(_ token: String?, forHost hostID: String) throws {
        lock.withLock {
            tokens[hostID] = token
            writes += 1
        }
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
    return LocalEngineConfig(enginePath: engine, toolPath: tool, root: root)
}

/// Waits until the connection is ready. Fails after 30 seconds.
private func waitReady(_ connection: Connection) async throws {
    try await withThrowingTaskGroup(of: Void.self) { group in
        group.addTask {
            for await event in connection.events {
                if case .state(.ready) = event { return }
                if case .state(.rejected(let code)) = event { throw LocalEngineError.didNotStart("rejected: \(code)") }
            }
        }
        group.addTask {
            try await Task.sleep(for: .seconds(30))
            throw LocalEngineError.didNotStart("not ready in 30 seconds")
        }
        try await group.next()
        group.cancelAll()
    }
}

@Test func a07_theAppStartsTheLocalEngineAndConnects() async throws {
    let config = try engineConfig()
    defer { try? FileManager.default.removeItem(at: config.root) }
    let tokens = MemoryTokens()
    let engine = LocalEngine(config: config, tokens: tokens)

    let record = try await engine.start(record: nil)
    #expect(await engine.isRunning)
    #expect(record.name == "This Mac")
    #expect(record.shortName == "This")
    #expect(record.colorHex == "#60a5fa")
    #expect(record.endpoint == .local(socketPath: config.socketPath))
    #expect(BastionID.isValid(record.id) && BastionID.isValid(record.deviceID))
    let token = try #require(try tokens.token(forHost: record.id), "the token is in the token store")
    #expect(token.count == 64)
    let build = try #require(await engine.build, "the build string of the engine is known after start")

    let connection = Connection(
        dialer: LocalSocketDialer(path: config.socketPath),
        credentials: Credentials(deviceID: record.deviceID, token: token, build: build))
    await connection.start()
    try await waitReady(connection)
    await connection.stop()

    await engine.stop()
    #expect(await engine.isRunning == false)
    #expect(!FileManager.default.fileExists(atPath: config.socketPath), "the engine removed its socket at the stop")

    // A second start with the record of the first one: the same device, the same token.
    let writes = tokens.writes
    let again = try await engine.start(record: record)
    #expect(again == record)
    #expect(tokens.writes == writes, "no new token for a device that has one")
    let second = Connection(
        dialer: LocalSocketDialer(path: config.socketPath),
        credentials: Credentials(deviceID: record.deviceID, token: token, build: build))
    await second.start()
    try await waitReady(second)
    await second.stop()
    await engine.stop()
}

@Test func a07_aMissingProgramIsAClearError() async throws {
    let root = URL(fileURLWithPath: "/tmp/pw-\(UUID().uuidString.prefix(8))")
    let missing = URL(fileURLWithPath: "/nonexistent/bastiond")
    let engine = LocalEngine(config: LocalEngineConfig(enginePath: missing, toolPath: missing, root: root), tokens: MemoryTokens())
    await #expect(throws: LocalEngineError.notRunnable(missing.path)) { try await engine.start(record: nil) }
    #expect(await engine.isRunning == false)
    #expect(!FileManager.default.fileExists(atPath: root.path), "nothing is made when the program is missing")
}

@Test func a07_theTokenIsNeverAnArgument() async throws {
    // While the engine runs, no process of this user shows the token in its command line.
    let config = try engineConfig()
    defer { try? FileManager.default.removeItem(at: config.root) }
    let tokens = MemoryTokens()
    let engine = LocalEngine(config: config, tokens: tokens)
    let record = try await engine.start(record: nil)
    let token = try #require(try tokens.token(forHost: record.id))

    let ps = Process()
    ps.executableURL = URL(fileURLWithPath: "/bin/ps")
    ps.arguments = ["-axww", "-o", "command="]
    let pipe = Pipe()
    ps.standardOutput = pipe
    try ps.run()
    let listing = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    ps.waitUntilExit()
    #expect(!listing.contains(token))
    await engine.stop()
}
