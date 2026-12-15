import Foundation
import Testing
@testable import BastionKit

private actor A3788Mac: TransportDialer {
    let host = BastionID.make()
    let version: UInt32
    let wait = BNChat.with {
        $0.chatID = BastionID.make()
        $0.workspaceID = BastionID.make()
        $0.agent = "claude"
        $0.account = "Work"
        $0.state = .limitWait
        $0.lastSeq = 3
        $0.resetsAtMs = 1
    }
    private(set) var changes: [BNUpdateChat] = []
    private(set) var retries: [BNRetryChat] = []
    init(_ version: UInt32) { self.version = version }
    func dial() -> any Transport { Wire(host: self) }

    func reply(_ command: BNCommand) -> BNCommandResult? {
        var result = BNCommandResult()
        result.commandID = command.commandID
        switch command.body {
        case .updateChat(let update):
            changes.append(update)
            var next = wait
            next.account = update.account
            next.lastSeq += 1
            next.resetsAtMs = 0
            switch update.account {
            case "Lost": return nil
            case "Rejected":
                result.error.code = .failedPrecondition
                result.error.message = "Private error details"
                return result
            case "Pending": next = wait
            case "Another": next.chatID = BastionID.make()
            case "Stale": next.lastSeq = wait.lastSeq
            case "Mismatch": next.account = "Different"
            case "Wrong": result.done = BNDone(); return result
            default: break
            }
            result.chat = next
        case .retryChat(let retry):
            retries.append(retry)
            switch retries.count {
            case 1: result.chat = wait
            case 2: return nil
            default: result.done = BNDone()
            }
        default:
            Issue.record("Unexpected fallback command")
            return nil
        }
        return result
    }

    private struct Wire: Transport {
        let host: A3788Mac
        let inbound = AsyncStream<Data>.makeStream()
        func receive() async throws -> Data? {
            var stream = inbound.stream.makeAsyncIterator()
            return await stream.next()
        }
        func close() async { inbound.continuation.finish() }
        func send(_ frame: Data) async throws {
            guard case .message(let packet) = try FrameCodec.decodeFromClient(frame) else { return }
            var reply = BNHostMessage()
            switch packet.body {
            case .hello:
                reply.welcome.protocol = host.version
                reply.welcome.hostID = host.host
            case .ping(let ping): reply.pong.nonce = ping.nonce
            case .command(let command):
                guard let answer = await host.reply(command) else { inbound.continuation.finish(); return }
                reply.commandResult = answer
            default: return
            }
            inbound.continuation.yield(try FrameCodec.encode(reply))
        }
    }
}

@Test(arguments: [UInt32(1), Limits.protocolVersion])
func a3788_waitNeedsOneCurrentMacAndAMatchingReceiptBeforeSeparateRetry(_ version: UInt32) async throws {
    let host = A3788Mac(version)
    let client = Connection(dialer: host, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    defer { Task { await client.stop() } }
    let generation = try await ready91(client)
    let waiting = host.wait
    let id = host.host
    func move(_ name: String) async throws -> BNChat {
        try await client.updateChat(waiting, account: name, generation: generation, expectedHostID: id)
    }
    await #expect(throws: ConnectionError.stopped) {
        try await client.updateChat(waiting, account: "Other", generation: generation, expectedHostID: BastionID.make())
    }
    if version != Limits.protocolVersion {
        await #expect(throws: CommandError.self) { try await move("Reserve") }
        #expect(await host.changes.isEmpty)
        return
    }
    var invalid = waiting
    invalid.chatID = ""
    let bad = invalid
    await #expect(throws: CommandError.self) {
        try await client.updateChat(bad, account: "Reserve", generation: generation, expectedHostID: id)
    }
    await #expect(throws: CommandError.self) { try await move(waiting.account) }
    await #expect(throws: CommandError.self) { try await move(" ") }
    await #expect(throws: CommandError.self) {
        try await client.retryChat(waiting, generation: generation, expectedHostID: id)
    }
    #expect(await host.changes.isEmpty)
    #expect(await host.retries.isEmpty)
    for name in ["Wrong", "Another", "Stale", "Mismatch"] {
        await #expect(throws: CommandError.self) { try await move(name) }
    }
    await #expect(throws: CommandError(code: .failedPrecondition, message: "The Mac declined the change. Check the waiting chat.")) {
        try await move("Rejected")
    }
    let earlier = try await move("Pending")
    #expect(earlier == waiting)
    let next = try await move("Reserve")
    let update = try #require(await host.changes.last)
    let expected = BNUpdateChat.with { $0.chatID = waiting.chatID; $0.account = "Reserve" }
    #expect(update == expected)
    #expect(next.chatID == waiting.chatID && next.account == "Reserve")
    #expect(await host.retries.isEmpty)
    await #expect(throws: ConnectionError.stopped) { try await move("Lost") }
    let second = try await ready91(client)
    await #expect(throws: ConnectionError.stopped) { try await move("Stale connection") }
    await #expect(throws: CommandError.self) {
        try await client.retryChat(next, generation: second, expectedHostID: id)
    }
    await #expect(throws: ConnectionError.stopped) {
        try await client.retryChat(next, generation: second, expectedHostID: id)
    }
    let third = try await ready91(client)
    await #expect(throws: ConnectionError.stopped) {
        try await client.retryChat(next, generation: second, expectedHostID: id)
    }
    try await client.retryChat(next, generation: third, expectedHostID: id)
    let changes = await host.changes
    #expect(changes.map(\.account) == ["Wrong", "Another", "Stale", "Mismatch", "Rejected", "Pending", "Reserve", "Lost"])
    let retries = await host.retries
    #expect(retries.map(\.chatID) == Array(repeating: next.chatID, count: 3))
}
