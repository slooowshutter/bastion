import Foundation
import Testing
@testable import BastionKit

private func apps61() -> BNTailnet {
    .with {
        $0.host = "studio"
        $0.devices = [
            .with {
                $0.name = "phone"
                $0.os = "iOS"
                $0.address = "100.80.0.2"
                $0.online = true
                $0.apps = ["Ana’s iPhone"]
            },
            .with {
                $0.name = "laptop"
                $0.os = "macOS"
                $0.address = "fd7a:115c:a1e0::2"
                $0.online = true
                $0.apps = ["Build Mac", "Café"]
                $0.testable = true
            }
        ]
    }
}

@Test func a4561_onlyNamesFromConnectedAppsInTheReportedOrder() {
    var report = apps61()
    #expect(TailnetApps.safeName("Ana’s iPhone"))
    #expect(TailnetApps(report, endpoint: nil)?.names == ["Ana’s iPhone", "Build Mac", "Café"])
    report.devices[0].apps = []
    report.devices[0].online = false
    report.devices[1].apps = []
    report.devices[1].testable = false
    #expect(TailnetApps(report, endpoint: nil)?.names == [])
    report.devices = []
    #expect(TailnetApps(report, endpoint: nil)?.names == [])
}

@Test func a4561_unsafeAppLabelsNeverBecomePartialResults() {
    for label in ["", " ", " Private", "Build\nMac", "A\u{202E}B", "A\u{200D}B", "api key", "100.80.0.2",
                  "fd7a:115c:a1e0::2", "laptop.example.ts.net", "a@b", BastionID.make(), "BUILD MAC",
                  "Cafe\u{301}", String(repeating: "x", count: Limits.deviceNameMax + 1)] {
        var report = apps61()
        report.devices[0].apps.append(label)
        #expect(TailnetApps(report, endpoint: nil) == nil)
    }
}

@Test func a4561_badPeerIdentityOrConnectivityInvalidatesTheRead() throws {
    let report = apps61()
    let ip = try #require(URL(string: "ws://100.80.0.2/v1/socket"))
    let dns = try #require(URL(string: "ws://laptop.example.ts.net/v1/socket"))
    #expect(TailnetApps(report, endpoint: ip) == nil)
    #expect(TailnetApps(report, endpoint: dns) == nil)
    func rejected(_ change: (inout BNTailnet) -> Void) {
        var bad = report
        change(&bad)
        #expect(TailnetApps(bad, endpoint: nil) == nil)
    }
    rejected { $0.host = "phone" }
    rejected { $0.host = "" }
    rejected { $0.devices[0].online = false }
    rejected { $0.devices[1].apps = [] }
    rejected { $0.devices[0].name = "Laptop" }
    rejected { $0.devices[0].address = "100.128.0.1" }
    rejected { $0.devices[0].address = "fd7a:115c:a1e0::2" }
    rejected { $0.devices[1].address = "fd7a:115c:a1e0::02" }
}

private actor AppsHost61: TransportDialer {
    let host = BastionID.make()
    let version: UInt32
    private(set) var reads = 0

    init(_ version: UInt32) { self.version = version }
    func dial() -> any Transport { Channel(server: self) }

    private func answer(_ command: BNCommand, to channel: Channel) throws {
        guard case .readTailnet = command.body else {
            Issue.record("Unexpected command during the connected apps read")
            channel.input.continuation.finish()
            return
        }
        reads += 1
        var reply = BNHostMessage()
        reply.commandResult.commandID = command.commandID
        switch reads {
        case 1:
            reply.commandResult.error.code = .failedPrecondition
            reply.commandResult.error.message = "Private diagnostic"
        case 2:
            reply.commandResult.tailnet = apps61()
            reply.commandResult.tailnet.devices[0].online = false
        case 3: return
        case 4:
            channel.input.continuation.finish()
            return
        default:
            reply.commandResult.tailnet = apps61()
        }
        channel.input.continuation.yield(try FrameCodec.encode(reply))
    }

    private struct Channel: Transport {
        let server: AppsHost61
        let input = AsyncStream<Data>.makeStream()
        func receive() async -> Data? {
            var next = input.stream.makeAsyncIterator()
            return await next.next()
        }
        func close() async { input.continuation.finish() }
        func send(_ frame: Data) async throws {
            guard case .message(let packet) = try FrameCodec.decodeFromClient(frame) else { return }
            var reply = BNHostMessage()
            switch packet.body {
            case .hello:
                reply.welcome.protocol = server.version
                reply.welcome.hostID = server.host
            case .ping(let ping): reply.pong.nonce = ping.nonce
            case .command(let command):
                try await server.answer(command, to: self)
                return
            default: return
            }
            input.continuation.yield(try FrameCodec.encode(reply))
        }
    }
}

@Test(arguments: [Limits.protocolVersionMin, Limits.protocolVersion])
func a4561_aSingleExplicitReadBoundToOneLiveConnection(_ version: UInt32) async throws {
    let host = AppsHost61(version)
    let client = Connection(dialer: host, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    defer { Task { await client.stop() } }
    let current = try await ready91(client)
    @Sendable func check(_ generation: Int) async throws -> TailnetApps {
        try await client.tailnetApps(generation: generation, expectedHostID: host.host)
    }

    await #expect(throws: ConnectionError.stopped) {
        try await client.tailnetApps(generation: current, expectedHostID: BastionID.make())
    }
    await #expect(throws: ConnectionError.stopped) { try await check(current - 1) }
    if version != Limits.protocolVersion {
        await #expect(throws: CommandError.self) { try await check(current) }
        #expect(await host.reads == 0)
        return
    }
    #expect(await host.reads == 0)
    for _ in 0..<2 {
        do {
            _ = try await check(current)
            Issue.record("Accepted a refused or inconsistent result")
        } catch let error as CommandError {
            #expect(error.code == .failedPrecondition && !error.message.contains("Private"))
        }
    }
    #expect(await host.reads == 2)

    let waiting = Task { try await check(current) }
    let deadline = ContinuousClock.now.advanced(by: .seconds(Limits.engineStopWait))
    while await host.reads == 2 && ContinuousClock.now < deadline { await Task.yield() }
    try #require(await host.reads == 3)
    waiting.cancel()
    await #expect(throws: CancellationError.self) { try await waiting.value }
    await #expect(throws: ConnectionError.stopped) { try await check(current) }
    let next = try await ready91(client)
    await #expect(throws: ConnectionError.stopped) { try await check(current) }
    #expect(await host.reads == 4)
    let names = try await check(next).names
    #expect(names == ["Ana’s iPhone", "Build Mac", "Café"])
    #expect(await host.reads == 5)
}
