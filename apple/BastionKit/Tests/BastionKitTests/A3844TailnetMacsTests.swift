import Foundation
import Testing
@testable import BastionKit

private func peer44(_ name: String, _ address: String, os: String = "macOS", online: Bool = true) -> BNTailnetDevice {
    .with {
        $0.name = name
        $0.address = address
        $0.os = os
        $0.online = online
    }
}

private func report44(_ peers: [BNTailnetDevice]) -> BNTailnet {
    .with {
        $0.host = "studio"
        $0.devices = peers
    }
}

@Test func a3844_preservesHostOrderAndOfflineMacsButExcludesSelfAndOtherPlatforms() throws {
    let laptop = peer44("Travel-1", "fd7a:115c:a1e0::12")
    let mini = peer44("mini", "100.72.0.6", online: false)
    let report = report44([
        peer44("Studio", "100.72.0.2"), laptop, peer44("phone", "100.72.0.3", os: "iOS"),
        peer44("alias", "100.72.0.4"), peer44("unknown", "100.72.0.5", os: "macOS "), mini,
    ])
    let endpoint = try #require(URL(string: "ws://100.72.0.4/v1/socket"))
    #expect(report.selectableMacs(endpoint: endpoint) == [laptop, mini])
    let dns = try #require(URL(string: "ws://alias.example.ts.net/v1/socket"))
    #expect(report.selectableMacs(endpoint: dns) == [laptop, mini])
}

@Test func a3844_excludesBothSidesOfEveryAmbiguousChoice() {
    let only = peer44("work", "100.72.0.10")
    let report = report44([
        peer44("one", "100.72.0.1"), peer44("two", "100.72.0.1", os: "linux"),
        peer44("three", "fd7a:115c:a1e0::3"), peer44("four", "[FD7A:115C:A1E0::3]"),
        peer44("mini", "100.72.0.5"), peer44("Mini", "100.72.0.6"), only,
    ])
    #expect(report.selectableMacs(endpoint: nil) == [only])
}

@Test func a3844_rejectsMalformedLabelsAndNoncanonicalOrNonTailnetAddresses() {
    for name in ["", "-option", "option-", "a.b", "sp ace", "a\n", "a\u{202e}b", String(repeating: "a", count: Limits.deviceNameMax + 1)] {
        let report = report44([peer44(name, "100.72.0.1")])
        #expect(report.selectableMacs(endpoint: nil) == [])
    }
    for address in ["", "127.0.0.1", "100.128.0.1", "100.72.0.1:22", "100.72.0.1\0", "::1",
                    "[fd7a:115c:a1e0::1]", "fd7a:115c:a1e0::01", "FD7A:115C:A1E0::1", "fd7a:115c:a1e0::1%1"] {
        #expect(report44([peer44("mini", address)]).selectableMacs(endpoint: nil) == [])
    }
    var report = report44([peer44("mini", "100.72.0.1")])
    report.host = ""
    #expect(report.selectableMacs(endpoint: nil) == nil)
}

private actor TailnetWire44: TransportDialer {
    let host = BastionID.make()
    let version: UInt32
    private(set) var reads = 0

    init(_ version: UInt32) { self.version = version }
    func dial() -> any Transport { Channel(wire: self) }

    private func answer(_ command: BNCommand) -> BNCommandResult? {
        guard case .readTailnet = command.body else {
            Issue.record("Unexpected command")
            return nil
        }
        reads += 1
        var result = BNCommandResult()
        result.commandID = command.commandID
        switch reads {
        case 1:
            result.error.code = .failedPrecondition
            result.error.message = "Private host details"
        case 2: return nil
        default:
            result.tailnet = report44([peer44("mini", "100.72.0.2"), peer44("phone", "100.72.0.3", os: "iOS")])
        }
        return result
    }

    private struct Channel: Transport {
        let wire: TailnetWire44
        let inbound = AsyncStream<Data>.makeStream()
        func receive() async -> Data? {
            var next = inbound.stream.makeAsyncIterator()
            return await next.next()
        }
        func close() async { inbound.continuation.finish() }
        func send(_ frame: Data) async throws {
            guard case .message(let request) = try FrameCodec.decodeFromClient(frame) else { return }
            var reply = BNHostMessage()
            switch request.body {
            case .hello:
                reply.welcome.protocol = wire.version
                reply.welcome.hostID = wire.host
            case .ping(let ping): reply.pong.nonce = ping.nonce
            case .command(let command):
                guard let answer = await wire.answer(command) else {
                    inbound.continuation.finish()
                    return
                }
                reply.commandResult = answer
            default: return
            }
            inbound.continuation.yield(try FrameCodec.encode(reply))
        }
    }
}

@Test(arguments: [Limits.protocolVersionMin, Limits.protocolVersion])
func a3844_oneReadOnTheVerifiedHostWithNoReplayOrRawErrors(_ version: UInt32) async throws {
    let wire = TailnetWire44(version)
    let client = Connection(dialer: wire, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    defer { Task { await client.stop() } }
    let generation = try await ready91(client)
    func read(_ epoch: Int) async throws -> [BNTailnetDevice] {
        try await client.tailnetMacs(generation: epoch, expectedHostID: wire.host)
    }
    await #expect(throws: ConnectionError.stopped) {
        try await client.tailnetMacs(generation: generation, expectedHostID: BastionID.make())
    }
    await #expect(throws: ConnectionError.stopped) { try await read(generation - 1) }
    if version != Limits.protocolVersion {
        await #expect(throws: CommandError.self) { try await read(generation) }
        #expect(await wire.reads == 0)
        return
    }
    #expect(await wire.reads == 0)
    do {
        _ = try await read(generation)
        Issue.record("An unavailable tailnet was accepted")
    } catch let error as CommandError {
        #expect(error.code == .failedPrecondition && !error.message.contains("Private"))
    }
    #expect(await wire.reads == 1)
    await #expect(throws: ConnectionError.stopped) { try await read(generation) }
    let fresh = try await ready91(client)
    await #expect(throws: ConnectionError.stopped) { try await read(generation) }
    #expect(await wire.reads == 2)
    let peers = try await read(fresh)
    #expect(peers == [peer44("mini", "100.72.0.2")])
    #expect(await wire.reads == 3)
}
