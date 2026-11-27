import AppKit
import Foundation
import PitwallKit
import Testing

@testable import PitwallMacUI

// Fix wave "mac" (25 Nov 2026): the bench of its tests. An `AppModel` on the
// dock, joined to one machine in memory ("Box") that the test scripts.

/// A host in memory: it welcomes the app, sends `snapshot` on the `host`
/// stream, and answers each command with `answer` (`done` when it gives
/// nothing). It keeps the commands it got.
actor FixHost {
    private var queue: [Data?] = []
    private var waiter: CheckedContinuation<Data?, Never>?
    private let snapshot: PWHostSnapshot
    private let answer: @Sendable (PWCommand) -> PWCommandResult.OneOf_Result?
    private(set) var commands: [PWCommand] = []

    init(snapshot: PWHostSnapshot, answer: @escaping @Sendable (PWCommand) -> PWCommandResult.OneOf_Result?) {
        self.snapshot = snapshot
        self.answer = answer
    }

    func next() async -> Data? {
        if !queue.isEmpty { return queue.removeFirst() }
        return await withCheckedContinuation { waiter = $0 }
    }

    private func push(_ frame: Data?) {
        if let waiter {
            self.waiter = nil
            waiter.resume(returning: frame)
        } else {
            queue.append(frame)
        }
    }

    func cut() { push(nil) }

    func received(_ frame: Data) {
        guard case .message(let message)? = try? FrameCodec.decodeFromClient(frame) else { return }
        var reply = PWHostMessage()
        switch message.body {
        case .hello:
            reply.welcome.protocol = 2
            reply.welcome.hostID = "host-box"
            reply.welcome.features = ["terminals", "workspaces"]
        case .ping(let ping):
            reply.pong.nonce = ping.nonce
        case .subscribe(let subscribe):
            guard subscribe.stream == "host" else { return }
            reply.resumeReset.handle = subscribe.handle
            reply.resumeReset.epoch = 1
            reply.resumeReset.reason = .snapshotOnly
            reply.resumeReset.host.snapshot = snapshot
        case .command(let command):
            commands.append(command)
            reply.commandResult.commandID = command.commandID
            reply.commandResult.result = answer(command) ?? .done(PWDone())
        default:
            return
        }
        if let frame = try? FrameCodec.encode(reply) { push(frame) }
    }
}

private struct FixDialer: TransportDialer {
    let host: FixHost
    func dial() async throws -> any Transport { FixTransport(host: host) }
}

private struct FixTransport: Transport {
    let host: FixHost
    func send(_ frame: Data) async throws { await host.received(frame) }
    func receive() async throws -> Data? { await host.next() }
    func close() async { await host.cut() }
}

private struct FixTokens: TokenStore {
    func token(forHost hostID: String) throws -> String? { "token" }
    func setToken(_ token: String?, forHost hostID: String) throws {}
}

/// The app with one machine, "Box" (record `rec-box`), in memory.
@MainActor
func withFixApp(
    snapshot: PWHostSnapshot = PWHostSnapshot(), answer: @escaping @Sendable (PWCommand) -> PWCommandResult.OneOf_Result? = { _ in nil },
    _ test: @MainActor (AppModel, DockAppHost) async throws -> Void
) async throws {
    let suite = "pitwall.test.fix.\(UUID().uuidString)"
    let root = URL(fileURLWithPath: "/tmp/pw-fix-\(UUID().uuidString.prefix(8))")
    let dock = dockHost()
    let app = AppModel(
        config: AppConfig(
            enginePath: root.appendingPathComponent("pitwalld"), toolPath: root.appendingPathComponent("pitwall"),
            hostsFile: root.appendingPathComponent("hosts.json"), localRoot: root),
        tokens: FixTokens(), defaults: try #require(UserDefaults(suiteName: suite)), dock: dock)
    app.appIsActive = { false }
    let host = FixHost(snapshot: snapshot, answer: answer)
    app.dialer = { _ in FixDialer(host: host) }
    let record = HostRecord(
        id: "rec-box", name: "Box", shortName: "box", colorHex: "#5b8def",
        endpoint: .webSocket(url: try #require(URL(string: "ws://100.64.0.7:7433/v1/socket"))), deviceID: "device-mac")
    // In the host file, as a paired machine is: the app writes its first host ID there.
    try HostRecordFile(url: root.appendingPathComponent("hosts.json")).save([record])
    try await app.addHost(record)
    try await a35Until("Box is connected") { app.chat.isReady("rec-box") }
    do {
        try await test(app, dock)
    } catch {
        await app.stop()
        throw error
    }
    await app.stop()
    UserDefaults.standard.removePersistentDomain(forName: suite)
    try? FileManager.default.removeItem(at: root)
}
