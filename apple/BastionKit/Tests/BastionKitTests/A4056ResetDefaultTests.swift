import Foundation
import Testing
@testable import BastionKit

@Test func a4056_theChoiceNamesAnExactOrganizationAndPreservesChatChoices() throws {
    for old in ["", "on", "off"] {
        var org = organization91()
        org.accounts = []
        org.continueAtReset = old
        let policy = try #require(ResetDefault(org, in: [org]))
        #expect(policy.automatic == (old != "off"))
        let request = policy.request
        #expect(request.organizationID == org.organizationID && request.createdMs == org.createdMs)
        #expect(request.organizationName == org.name && request.expectedContinueAtReset == old)
        #expect(request.continueAtReset == (old == "off" ? "on" : "off"))
        let note = policy.confirmation(on: "Mac")
        #expect(note.contains("Studio on Mac") && note.contains("own setting"))
        var next = org
        next.continueAtReset = request.continueAtReset
        next.accounts = Array(organization91().accounts.prefix(1))
        let updated = try #require(ResetDefault(next, in: [next]))
        #expect(updated.confirmsChange(from: policy))
        #expect(!policy.confirmsChange(from: policy))
        #expect(ResetDefault(org, in: [org, org]) == nil)
        #expect(ResetDefault(org, in: [next]) == nil)
    }
}

@Test func a4056_unsafeUnknownReplacedOrAmbiguousOrganizationsHaveNoSwitch() throws {
    var org = organization91()
    org.name = "Café"
    let policy = try #require(ResetDefault(org, in: [org]))
    for choice in 0...5 {
        var invalid = org
        invalid.continueAtReset = "off"
        switch choice {
        case 0: invalid.name = "Cafe\u{301}"
        case 1: invalid.name = "Other"
        case 2: invalid.createdMs = 0
        case 3: invalid.organizationID = ""
        case 4: invalid.continueAtReset = "maybe"
        default: invalid.name = "bad\nname"
        }
        #expect(!policy.matches(invalid))
        if choice >= 2 { #expect(ResetDefault(invalid, in: [invalid]) == nil) }
        invalid.continueAtReset = ""
        #expect(ResetDefault(org, in: [invalid]) == nil || choice == 4)
    }
}

private actor ResetHost56: TransportDialer {
    let version: UInt32
    private(set) var changes: [BNSetResetDefault] = []
    init(_ version: UInt32) { self.version = version }
    func dial() -> any Transport { Wire(host: self) }

    func reply(to request: BNSetResetDefault) -> BNCommandResult {
        changes.append(request)
        var result = BNCommandResult()
        var owner = BNOrganization()
        owner.organizationID = request.organizationID
        owner.createdMs = request.createdMs
        owner.name = request.organizationName
        owner.continueAtReset = request.continueAtReset
        switch changes.count {
        case 1:
            result.error.code = .failedPrecondition
            result.error.message = "do not echo this response"
            return result
        case 2: owner.createdMs += 1
        case 3: owner.continueAtReset = request.expectedContinueAtReset
        default: owner.accountChange = "manual"
        }
        result.organization = owner
        return result
    }

    private struct Wire: Transport {
        let host: ResetHost56
        let inbound = AsyncStream<Data>.makeStream()
        func receive() async throws -> Data? {
            var stream = inbound.stream.makeAsyncIterator()
            return await stream.next()
        }
        func close() async { inbound.continuation.finish() }

        func send(_ frame: Data) async throws {
            guard case .message(let packet) = try FrameCodec.decodeFromClient(frame) else { return }
            var answer = BNHostMessage()
            switch packet.body {
            case .hello: answer.welcome.protocol = host.version
            case .ping(let ping): answer.pong.nonce = ping.nonce
            case .command(let command):
                guard case .setResetDefault(let request) = command.body else {
                    Issue.record("Unexpected fallback command")
                    inbound.continuation.finish()
                    return
                }
                answer.commandResult = await host.reply(to: request)
                answer.commandResult.commandID = command.commandID
            default: return
            }
            inbound.continuation.yield(try FrameCodec.encode(answer))
        }
    }
}

@MainActor @Test(arguments: [UInt32(1), Limits.protocolVersion])
func a4056_boundCommandIsNeverReplacedByABroadOrganizationWrite(_ version: UInt32) async throws {
    let owner = organization91()
    let policy = try #require(ResetDefault(owner, in: [owner]))
    let host = ResetHost56(version)
    let client = Connection(dialer: host, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    let generation = try await ready91(client)
    await #expect(throws: ConnectionError.stopped) {
        try await client.setResetDefault(policy, generation: generation + 1)
    }
    if version == 1 {
        await #expect(throws: CommandError.self) {
            try await client.setResetDefault(policy, generation: generation)
        }
        #expect(await host.changes.isEmpty)
    } else {
        for code in [BNErrorCode.failedPrecondition, .internal, .internal] {
            do {
                _ = try await client.setResetDefault(policy, generation: generation)
                Issue.record("An unconfirmed change succeeded")
            } catch let error as CommandError {
                #expect(error.code == code)
                #expect(!error.message.contains("do not echo"))
            }
        }
        let action = UsageChange<ResetDefault>()
        typealias Target = UsageChange<ResetDefault>.Target
        let target = Target(hostID: "host", machine: "Mac", connection: client, policy: policy)
        #expect(await action.prepare(target) { target })
        await action.confirm(current: { nil })
        #expect(await host.changes.count == 3)
        #expect(await action.prepare(target) { target })
        await action.confirm(current: { target })
        #expect(action.confirmed == nil && action.busy)
        var updated = owner
        updated.continueAtReset = "off"
        updated.accountChange = "manual"
        let next = try #require(ResetDefault(updated, in: [updated]))
        let confirmed = Target(hostID: target.hostID, machine: target.machine, connection: client, policy: next)
        action.updated(confirmed)
        let end = ContinuousClock.now.advanced(by: .seconds(Limits.handshakeTimeout))
        while action.confirmed == nil && ContinuousClock.now < end { await Task.yield() }
        #expect(action.confirmed == confirmed)
        #expect(await host.changes == Array(repeating: policy.request, count: 4))
    }
    await client.stop()
}
