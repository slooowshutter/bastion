import Foundation
import Testing
@testable import BastionKit

private actor HeaderHost11: TransportDialer {
    let identity = "café"
    let version: UInt32
    private(set) var received = 0
    private var next: (BNMcpHeaderKeys, BNCommandResult.OneOf_Result?, Bool)?
    private var held: (Data, AsyncStream<Data>.Continuation)?

    init(_ version: UInt32) { self.version = version }
    func dial() -> any Transport { Wire(host: self) }

    func expect(_ command: BNMcpHeaderKeys, _ reply: BNCommandResult.OneOf_Result?, hold: Bool = false) {
        if next != nil { Issue.record("The previous command did not arrive") }
        next = (command, reply, hold)
    }

    func waitForHeldReply() async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(Limits.engineStopWait))
        while held == nil && .now < deadline { await Task.yield() }
        try #require(held != nil)
    }

    func release() {
        if let (bytes, sink) = held { sink.yield(bytes) }
        held = nil
    }

    private func answer(_ command: BNCommand, to sink: AsyncStream<Data>.Continuation) throws {
        received += 1
        let plan = next
        next = nil
        var result = BNHostMessage()
        result.commandResult.commandID = command.commandID
        guard let (expected, reply, hold) = plan, command.body == .mcpHeaderKeys(expected) else {
            // Never print the request or the values inside it.
            Issue.record("Unexpected, altered or replayed MCP key command")
            result.commandResult.done = BNDone()
            sink.yield(try FrameCodec.encode(result))
            return
        }
        guard let reply else { sink.finish(); return }
        result.commandResult.result = reply
        let bytes = try FrameCodec.encode(result)
        if hold { held = (bytes, sink) } else { sink.yield(bytes) }
    }

    private struct Wire: Transport {
        let host: HeaderHost11
        let inbound = AsyncStream<Data>.makeStream()
        func receive() async throws -> Data? {
            var iterator = inbound.stream.makeAsyncIterator()
            return await iterator.next()
        }
        func close() async { inbound.continuation.finish() }
        func send(_ frame: Data) async throws {
            guard case .message(let packet) = try FrameCodec.decodeFromClient(frame) else { return }
            var answer = BNHostMessage()
            switch packet.body {
            case .hello:
                answer.welcome.protocol = host.version
                answer.welcome.hostID = host.identity
            case .ping(let ping): answer.pong.nonce = ping.nonce
            case .command(let command):
                try await host.answer(command, to: inbound.continuation)
                return
            default: return
            }
            inbound.continuation.yield(try FrameCodec.encode(answer))
        }
    }
}

private func withHost11(
    _ version: UInt32 = Limits.protocolVersion, _ test: (HeaderHost11, Connection, Int) async throws -> Void
) async throws {
    let host = HeaderHost11(version)
    let client = Connection(dialer: host, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    defer { Task { await client.stop() } }
    let generation = try await ready91(client)
    try await test(host, client, generation)
}

private let target11 = BNMcpHeaderTarget.with {
    $0.serverID = BastionID.make()
    $0.createdMs = 1
    $0.url = "https://calendar.example/mcp"
    $0.headerName = "X-Api-Key"
}
private let original11 = BNMcpHeaderKey.with { $0.keyID = "primary"; $0.name = "Original" }
private let backup11 = BNMcpHeaderKey.with { $0.keyID = BastionID.make(); $0.name = "Second" }

private func request11(_ action: BNMcpHeaderKeys.OneOf_Action = .read(.init()), _ revision: String = "") -> BNMcpHeaderKeys {
    .with { $0.target = target11; $0.expectedRevision = revision; $0.action = action }
}

private func list11(_ keys: [BNMcpHeaderKey]) -> BNMcpHeaderList {
    .with { $0.target = target11; $0.revision = BastionID.make(); $0.keys = keys }
}

@Test func a4111_eachEditBindsThePreviousRevisionAndOrderToOneTarget() async throws {
    try await withHost11 { host, client, generation in
        var renamed = original11
        renamed.name = "Office"
        let steps: [(BNMcpHeaderKeys.OneOf_Action, [BNMcpHeaderKey])] = [
            (.read(.init()), [original11]),
            (.add(.with { $0.name = backup11.name; $0.value = BastionID.make() }), [original11, backup11]),
            (.replace(.with { $0.keyID = backup11.keyID; $0.value = BastionID.make() }), [original11, backup11]),
            (.rename(renamed), [renamed, backup11]),
            (.order(.with { $0.keyIds = [backup11.keyID, renamed.keyID] }), [backup11, renamed]),
            (.removeID(renamed.keyID), [backup11]),
            (.removeID(backup11.keyID), []),
        ]
        var revision = ""
        for (action, keys) in steps {
            let request = request11(action, revision)
            let reply = list11(keys)
            await host.expect(request, .mcpHeaderList(reply))
            let result = try await client.mcpHeaderKeys(request, generation: generation, expectedHostID: host.identity)
            #expect(result == reply)
            revision = result.revision
        }
        #expect(await host.received == steps.count)
    }
}

@Test(arguments: [UInt32(1), Limits.protocolVersion])
func a4111_unboundOldProtocolOrWrongWelcomeNeverSendsHeaders(_ version: UInt32) async throws {
    try await withHost11(version) { host, client, generation in
        let write = request11(.add(.with { $0.name = backup11.name; $0.value = BastionID.make() }), BastionID.make())
        for request in [request11(), write] {
            await #expect(throws: CommandError.self) { try await client.run(.mcpHeaderKeys(request)) }
            if version == 1 {
                await #expect(throws: CommandError.self) {
                    try await client.mcpHeaderKeys(request, generation: generation, expectedHostID: host.identity)
                }
            } else {
                for id in ["", " ", "different", "cafe\u{301}"] {
                    await #expect(throws: ConnectionError.stopped) {
                        try await client.mcpHeaderKeys(request, generation: generation, expectedHostID: id)
                    }
                }
            }
        }
        #expect(await host.received == 0)
    }
}

@Test func a4111_invalidLabelsValuesAndCommandShapesNeverReachTheWire() async throws {
    let label = String(repeating: "a", count: Limits.vaultNameMaxBytes)
    let value = String(repeating: "b", count: Limits.secretMaxBytes)
    #expect(BNMcpHeaderKey.validName(label))
    #expect(BNMcpHeaderKey.validValue(value))
    for bad in ["", " padded", "padded ", "a\nb", "a\0b", "a\tb"] {
        #expect(!BNMcpHeaderKey.validName(bad))
        #expect(!BNMcpHeaderKey.validValue(bad))
    }
    #expect(!BNMcpHeaderKey.validName(label + "é"))
    #expect(!BNMcpHeaderKey.validName("a\u{202e}b"))
    #expect(!BNMcpHeaderKey.validValue(value + "c"))
    let unknown = try BNMcpHeaderKeys(serializedBytes: [UInt8(0xf8), 0x07, 0x01]).unknownFields
    try await withHost11 { host, client, generation in
        let edits: [(inout BNMcpHeaderKeys) -> Void] = [
            { $0.clearTarget() }, { $0.target.serverID = "invalid" }, { $0.target.createdMs = 0 },
            { $0.target.url = "http://calendar.example/" }, { $0.target.url = "https://calendar.example/#frag" },
            { $0.target.headerName = "HoST" }, { $0.target.headerName = "Bad Name" },
            { $0.unknownFields = unknown }, { $0.target.unknownFields = unknown }, { $0.read.unknownFields = unknown },
            { $0.action = nil }, { $0.expectedRevision = BastionID.make() },
        ]
        let revision = BastionID.make()
        let add = BNMcpHeaderValue.with { $0.name = backup11.name; $0.value = BastionID.make() }
        var malformed = edits.map { edit in var bad = request11(); edit(&bad); return bad }
        malformed += [
            request11(.add(add)), request11(.add(add), "bad"),
            request11(.add(.with { $0 = add; $0.keyID = backup11.keyID }), revision),
            request11(.add(.with { $0 = add; $0.unknownFields = unknown }), revision),
            request11(.add(.with { $0 = add; $0.value += "\r" }), revision),
            request11(.replace(.with { $0 = add; $0.keyID = backup11.keyID }), revision),
            request11(.rename(.with { $0 = backup11; $0.name = " " }), revision),
            request11(.removeID("bad"), revision),
            request11(.order(.init()), revision),
            request11(.order(.with { $0.keyIds = ["primary", "primary"] }), revision),
            request11(.order(.with { $0.keyIds = ["primary", "bad"] }), revision),
        ]
        for request in malformed {
            await #expect(throws: CommandError.self) {
                try await client.mcpHeaderKeys(request, generation: generation, expectedHostID: host.identity)
            }
        }
        #expect(await host.received == 0)
    }
}

@Test func a4111_malformedResultsAndUnconfirmedOrderAreRefused() async throws {
    let unknown = try BNMcpHeaderList(serializedBytes: [UInt8(0xf8), 0x07, 0x01]).unknownFields
    try await withHost11 { host, client, generation in
        let edits: [(inout BNMcpHeaderList) -> Void] = [
            { $0.clearTarget() }, { $0.target.serverID = BastionID.make() }, { $0.target.createdMs += 1 },
            { $0.target.url += "/other" }, { $0.target.headerName = "Authorization" }, { $0.revision = "" },
            { $0.unknownFields = unknown }, { $0.target.unknownFields = unknown }, { $0.keys[0].unknownFields = unknown },
            { $0.keys[0].keyID = "bad" }, { $0.keys[0].keyID = backup11.keyID },
            { $0.keys[0].name = "SECOND" }, { $0.keys[0].name = "Hidden\nlabel" },
        ]
        for edit in edits {
            var reply = list11([original11, backup11])
            edit(&reply)
            await host.expect(request11(), .mcpHeaderList(reply))
            await #expect(throws: CommandError.self) {
                try await client.mcpHeaderKeys(request11(), generation: generation, expectedHostID: host.identity)
            }
        }
        let before = list11([original11, backup11])
        let order = request11(.order(.with { $0.keyIds = [backup11.keyID, original11.keyID] }), before.revision)
        var sameRevision = before
        sameRevision.keys.reverse()
        for reply in [sameRevision, list11(before.keys), list11([backup11])] {
            await host.expect(order, .mcpHeaderList(reply))
            await #expect(throws: CommandError.self) {
                try await client.mcpHeaderKeys(order, generation: generation, expectedHostID: host.identity)
            }
        }
        #expect(await host.received == edits.count + 3)
    }
}

@Test func a4111_refusalsAndUnexpectedResultsDoNotExposeValues() async throws {
    try await withHost11 { host, client, generation in
        let marker = BastionID.make()
        let edit = request11(.replace(.with { $0.keyID = backup11.keyID; $0.value = marker }), BastionID.make())
        var echoed = backup11
        echoed.name = marker
        let replies: [BNCommandResult.OneOf_Result] = [
            .error(.with { $0.code = .failedPrecondition; $0.message = marker }),
            .done(.init()), .mcpHeaderList(list11([original11, echoed])),
        ]
        for reply in replies {
            await host.expect(edit, reply)
            do {
                _ = try await client.mcpHeaderKeys(edit, generation: generation, expectedHostID: host.identity)
                Issue.record("An unconfirmed or unsafe reply was accepted")
            } catch let error as CommandError {
                let leaked = String(describing: error).contains(marker)
                #expect(!leaked)
            }
        }
        #expect(await host.received == replies.count)
    }
}

@Test func a4111_cancelledOrLostEditsDoNotFollowTheNextConnection() async throws {
    try await withHost11 { host, client, generation in
        let edit = request11(.add(.with { $0.name = backup11.name; $0.value = BastionID.make() }), BastionID.make())
        await host.expect(edit, .mcpHeaderList(list11([original11, backup11])), hold: true)
        let pending = Task { try await client.mcpHeaderKeys(edit, generation: generation, expectedHostID: host.identity) }
        try await host.waitForHeldReply()
        pending.cancel()
        await #expect(throws: CancellationError.self) { try await pending.value }
        await host.release()
        await host.expect(edit, nil)
        await #expect(throws: (any Error).self) {
            try await client.mcpHeaderKeys(edit, generation: generation, expectedHostID: host.identity)
        }
        let next = try await ready91(client)
        #expect(next != generation)
        await #expect(throws: ConnectionError.stopped) {
            try await client.mcpHeaderKeys(edit, generation: generation, expectedHostID: host.identity)
        }
        let current = list11([original11])
        await host.expect(request11(), .mcpHeaderList(current))
        let result = try await client.mcpHeaderKeys(request11(), generation: next, expectedHostID: host.identity)
        #expect(result == current)
        #expect(await host.received == 3)
    }
}
