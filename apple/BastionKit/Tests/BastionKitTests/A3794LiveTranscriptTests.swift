import Foundation
import Testing
@testable import BastionKit

private actor ClockWire94: TransportDialer, Transport {
    private let events = AsyncStream<Data>.makeStream()
    private var handle: UInt32 = 0
    private(set) var commands = 0
    let time: UInt64

    init(_ time: UInt64) { self.time = time }
    func dial() -> any Transport { self }
    func close() { events.continuation.finish() }
    func receive() async -> Data? {
        var next = events.stream.makeAsyncIterator()
        return await next.next()
    }

    func send(_ frame: Data) throws {
        guard case .message(let request) = try FrameCodec.decodeFromClient(frame) else { return }
        var reply = BNHostMessage()
        switch request.body {
        case .hello:
            reply.welcome.protocol = Limits.protocolVersion
            reply.welcome.hostID = "paired"
            reply.welcome.hostTimeMs = time
        case .ping(let ping):
            reply.pong.nonce = ping.nonce
        case .subscribe(let sub) where sub.stream == "session:chat":
            handle = sub.handle
            reply.resumeReset.handle = handle
            reply.resumeReset.reason = .first
            reply.resumeReset.epoch = 1
            reply.resumeReset.session.seq = 1
            reply.resumeReset.session.chat.chatID = "chat"
            reply.resumeReset.session.chat.lastSeq = 2
        case .command:
            commands += 1
            return
        default: return
        }
        events.continuation.yield(try FrameCodec.encode(reply))
    }

    func completeReplay() throws {
        var message = BNHostMessage()
        message.sessionEvent.handle = handle
        message.sessionEvent.event.seq = 2
        message.sessionEvent.event.body = .turnStarted(.init())
        events.continuation.yield(try FrameCodec.encode(message))
    }
}

private func connection94(_ wire: ClockWire94) -> Connection {
    Connection(dialer: wire, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
}

@Test(arguments: [true, false], [true, false])
func a3794_clockOnlyWhileCaughtUpOnTheMatchingStream(_ valid: Bool, _ otherHost: Bool) async throws {
    let welcome = valid ? UInt64(Date().addingTimeInterval(250).timeIntervalSince1970 * 1000) : 0
    let host = ClockWire94(welcome)
    let link = connection94(host)
    await link.start()
    defer { Task { await link.stop() } }
    let generation = try await ready91(link)
    func clock(_ seq: UInt64, _ owner: String = "paired") async -> UInt64? {
        await link.liveChatTimeMs("chat", sequence: seq, generation: generation, expectedHostID: owner)
    }
    #expect(await clock(1) == nil)
    var events = link.chatEvents.makeAsyncIterator()
    await link.watchChat("chat")
    guard case .catchingUp("chat", true)? = await events.next(), case .reset("chat", _)? = await events.next() else {
        Issue.record("Expected an incomplete session reset")
        return
    }
    #expect(await clock(1) == nil)
    try await host.completeReplay()
    guard case .event("chat", _)? = await events.next(), case .catchingUp("chat", false)? = await events.next() else {
        Issue.record("Expected a complete session")
        return
    }
    #expect(await clock(1) == nil)
    #expect(await clock(3) == nil)
    #expect(await clock(2, "other") == nil)
    #expect(await link.liveChatTimeMs("chat", sequence: 2, generation: generation - 1, expectedHostID: "paired") == nil)
    let time = await clock(2)
    if valid {
        let reading = try #require(time)
        #expect(reading >= welcome)
    } else {
        #expect(time == nil)
    }
    // Restoring a matched device configuration would itself enqueue a registration command.
    // Exercise each invalidation on a fresh watch so every command remains unexpected.
    if otherHost {
        await link.setDeviceTool(DeviceToolSwitches(), name: "test", expectedHostID: "other")
        #expect(await clock(2) == nil)
    } else {
        await link.unwatchChat("chat")
        #expect(await clock(2) == nil)
    }
    #expect(await host.commands == 0)
}

@MainActor @Test func a3794_matchingResetAndIdentityRequiredEvenWithoutAnApproval() {
    let owner = connection94(ClockWire94(0))
    let other = connection94(ClockWire94(0))
    let model = ChatModel(chatID: "chat", connection: owner)
    #expect(!model.holdsCurrentTranscript(on: owner))
    var reset = BNSessionReset()
    reset.chat.chatID = "chat"
    reset.chat.createdMs = 100
    model.receive(.reset(chatID: "chat", reset))
    #expect(model.holdsCurrentTranscript(on: owner))
    #expect(!model.holdsCurrentTranscript(on: other))
    var message = BNHostMessage()
    message.hostEvent.chatUpserted = reset.chat
    message.hostEvent.chatUpserted.title = "Renamed"
    model.receive(message)
    #expect(model.holdsCurrentTranscript(on: owner))
    message.hostEvent.chatUpserted.createdMs = 200
    model.receive(message)
    #expect(!model.holdsCurrentTranscript(on: owner))
    reset.chat.chatID = "different"
    model.receive(.reset(chatID: "chat", reset))
    #expect(!model.holdsCurrentTranscript(on: owner))
}

@Test func a3794_zeroSkewIsDifferentFromMissingOrUntrustedTime() {
    let now = Date(timeIntervalSince1970: 1)
    #expect(Connection.verifiedHostClockOffset(hostTimeMs: 1000, now: now) == 0)
    #expect(Connection.verifiedHostClockOffset(hostTimeMs: 0, now: now) == nil)
    #expect(Connection.verifiedHostClockOffset(hostTimeMs: .max, now: now) == nil)
}
