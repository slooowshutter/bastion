import Foundation
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

// Test support of card A719: a model with one or two scripted hosts, a push
// handler on it with a permission and a registration of iOS that the test
// moves, and a host that refuses the push commands.

/// What iOS lets the app do, told by the test.
@MainActor
final class A719Permission {
    var value: PhoneNotificationPermission = .allowed
}

/// `registerForRemoteNotifications`, counted.
@MainActor
final class A719Remote: PhoneRemoteRegistration {
    private(set) var asks = 0
    func register() { asks += 1 }
}

/// The push commands that a refusing host got, by its port.
actor A719Refused {
    private(set) var count = 0
    func took() { count += 1 }
}

/// `PhoneTestDialer` that answers a push command with an error of the host
/// (`FAILED_PRECONDITION`), as a host does for a device that is not keyed.
struct A719Dialer: TransportDialer {
    let inner: PhoneTestDialer
    let refused: A719Refused?
    /// The host says `welcome` with protocol 1.
    var version1 = false
    /// The host never answers a push command.
    var mute = false
    var endpoint: URL? { inner.endpoint }

    func dial() async throws -> any Transport {
        guard refused != nil || version1 || mute else { return try await inner.dial() }
        let wire = PhoneTestWire()
        let dial = await inner.host.accept(wire)
        return A719Transport(inner: PhoneTestTransport(host: inner.host, dial: dial, wire: wire), refused: refused, version1: version1, mute: mute)
    }
}

struct A719Transport: Transport {
    let inner: PhoneTestTransport
    let refused: A719Refused?
    let version1: Bool
    let mute: Bool

    func send(_ frame: Data) async throws {
        if mute, case .message(let message) = try FrameCodec.decodeFromClient(frame), case .command(let command)? = message.body {
            switch command.body {
            case .registerPush?, .removePush?: return
            default: break
            }
        }
        if let refused, case .message(let message) = try FrameCodec.decodeFromClient(frame), case .command(let command)? = message.body {
            switch command.body {
            case .registerPush?, .removePush?:
                await refused.took()
                var reply = BNHostMessage()
                reply.commandResult.commandID = command.commandID
                reply.commandResult.error.code = .failedPrecondition
                // A host that echoes what it got: the phone must not log it whole.
                var text = "Push is for a paired phone."
                if case .registerPush(let register)? = command.body { text += " \(register.token)" }
                reply.commandResult.error.message = text
                await inner.wire.push(try FrameCodec.encode(reply))
                return
            default: break
            }
        }
        try await inner.send(frame)
    }

    func receive() async throws -> Data? {
        guard let frame = try await inner.receive() else { return nil }
        guard version1, case .message(var message) = try FrameCodec.decodeFromHost(frame), case .welcome? = message.body else { return frame }
        message.welcome.protocol = 1
        return try FrameCodec.encode(message)
    }

    func close() async { await inner.close() }
}

/// The log lines of the handler.
@MainActor
final class A719Lines {
    private(set) var all: [String] = []
    func add(_ line: String) { all.append(line) }
}

/// Holds the read of the permission until the test lets it go.
@MainActor
final class A719Gate {
    private(set) var closed = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func close() { closed = true }

    func open() {
        closed = false
        for waiter in waiting { waiter.resume() }
        waiting = []
    }

    func pass() async {
        guard closed else { return }
        await withCheckedContinuation { waiting.append($0) }
    }
}

/// One push handler on a model with `hosts.count` records, the first on port
/// 7433, the next on 7434, and so on.
@MainActor
struct A719Setup {
    let model: PhoneModel
    let hosts: [PhoneTestHost]
    let folder: PhoneTempFolder
    let handler: PushHandler
    let permission: A719Permission
    let remote: A719Remote
    let refused: A719Refused
    let lines: A719Lines
    let gate: A719Gate

    /// - `refusing`: the indexes of the hosts that refuse push commands.
    /// - `old`: hosts that speak protocol 1; `rejecting`: hosts that reject the
    ///   device; `keyless`: records with no host key.
    /// - `start`: the model dials. False: the records are read and nothing is connected.
    /// - `begin`: the handler begins at once; false: the test calls `begin()`.
    static func make(
        hosts count: Int = 1, enabled: Bool = true, permission start: PhoneNotificationPermission = .allowed,
        environment: BNPushEnvironment = .sandbox, refusing: Set<Int> = [], old: Set<Int> = [], rejecting: Set<Int> = [],
        keyless: Set<Int> = [], mute: Bool = false, start dial: Bool = true, begin: Bool = true
    ) async throws -> A719Setup {
        let folder = try PhoneTempFolder().make()
        let keys = MemoryDeviceKeys()
        var hosts: [PhoneTestHost] = []
        var records: [HostRecord] = []
        for index in 0..<count {
            let host = PhoneTestHost()
            await host.set(snapshot: phoneSnapshot(chatState: .idle))
            if rejecting.contains(index) { await host.set(rejectCode: .unknownDevice) }
            hosts.append(host)
            let url = URL(string: "ws://127.0.0.1:\(7433 + index)/v1/socket")
            var record = try await pairedRecord(name: "Mac \(index)", url: url, host: host, keys: keys)
            if keyless.contains(index) { record.hostKey = nil }
            records.append(record)
        }
        try folder.records.save(records)
        let refused = A719Refused()
        let served = hosts
        let model = PhoneModel(
            records: folder.records, pairing: folder.pairing, keys: keys, life: FakeLife(), names: FakeName(), colorFor: { _ in "#4ade80" },
            build: "test",
            makeDialer: { url in
                let index = (url.port ?? 7433) - 7433
                return A719Dialer(
                    inner: PhoneTestDialer(host: served[index], url: url), refused: refusing.contains(index) ? refused : nil,
                    version1: old.contains(index), mute: mute)
            },
            hasTailnet: { true }, timing: phoneTestTiming)
        let permission = A719Permission()
        permission.value = start
        let remote = A719Remote()
        let lines = A719Lines()
        let gate = A719Gate()
        let handler = PushHandler(
            model: model, enabled: enabled, environment: environment, topic: "com.marclamy.bastion",
            permission: {
                await gate.pass()
                return permission.value
            }, remote: remote, lines: { lines.add($0) })
        if begin { handler.begin() }
        if dial { model.start() }
        else { model.loadRecords() }
        return A719Setup(
            model: model, hosts: hosts, folder: folder, handler: handler, permission: permission, remote: remote, refused: refused,
            lines: lines, gate: gate)
    }

    /// Every host is `ready`.
    func ready() async {
        await phoneEventually("every host ready") { model.hosts.count == hosts.count && model.hosts.allSatisfy { $0.state == .ready } }
    }

    /// The `register_push` commands that host `index` got.
    func registers(_ index: Int = 0) async -> [BNRegisterPush] {
        await hosts[index].commands.compactMap { if case .registerPush(let register) = $0 { register } else { nil } }
    }

    /// How many `register_push` each host got.
    func registerCounts() async -> [Int] {
        var counts: [Int] = []
        for index in hosts.indices { counts.append(await registers(index).count) }
        return counts
    }

    /// How many `remove_push` each host got.
    func removeCounts() async -> [Int] {
        var counts: [Int] = []
        for index in hosts.indices { counts.append(await removes(index)) }
        return counts
    }

    /// How many push commands the refusing hosts got.
    func refusals() async -> Int { await refused.count }

    /// The number of `remove_push` commands that host `index` got.
    func removes(_ index: Int = 0) async -> Int {
        await hosts[index].commands.filter { if case .removePush = $0 { true } else { false } }.count
    }

    func end() async {
        await model.stop()
        folder.remove()
    }
}

/// A moment in which a command that should not come would have come.
func a719_settle() async {
    try? await Task.sleep(for: .milliseconds(300))
}

/// The root of the repository, from this file.
func a719_root(_ file: String = #filePath) -> URL {
    var url = URL(fileURLWithPath: file)
    for _ in 0..<5 { url = url.deletingLastPathComponent() }
    return url
}
