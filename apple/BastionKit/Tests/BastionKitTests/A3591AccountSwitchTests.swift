import Foundation
import Testing
@testable import BastionKit

func organization91() -> BNOrganization {
    var org = BNOrganization()
    org.organizationID = BastionID.make()
    org.name = "Studio"
    org.createdMs = 12
    org.accounts = ["claude", "codex", "claude", "acp", "codex"].enumerated().map { index, id in
        .with { $0.accountID = BastionID.make(); $0.agent = id; $0.name = "Account \(index)" }
    }
    return org
}

@Test func a3591_switchPreservesOrderWithinEachKindAndRequiresAUniqueOrganization() throws {
    let owner = organization91()
    let policy = try #require(AccountSwitch(owner, in: [owner]))
    #expect(policy.automatic)
    #expect(policy.orders == ["Claude Code · Account 0 → Account 2", "Codex · Account 1 → Account 4"])
    #expect(policy.request.expectedAccountChange.isEmpty)
    #expect(policy.request.accountChange == "manual")
    #expect(policy.confirmation(on: "Mac").contains("Studio on Mac"))
    var changed = owner
    changed.accountChange = "manual"
    #expect(policy.matches(changed))
    #expect(AccountSwitch(changed, in: [changed])?.request.accountChange == "automatic")
    changed.accounts.swapAt(1, 4)
    #expect(!policy.matches(changed))
    #expect(AccountSwitch(owner, in: [changed]) == nil)
    #expect(AccountSwitch(owner, in: [owner, owner]) == nil)
    for i in 0..<6 {
        var invalid = owner
        switch i {
        case 0: invalid.accountChange = "unknown"
        case 1: invalid.accounts[1].accountID = owner.accounts[2].accountID
        case 2: invalid.accounts[0].name = "account 2"
        case 3: invalid.accounts[0].name = "\n"
        case 4: invalid.accounts = Array(owner.accounts.prefix(2))
        default: invalid.accounts[0].agent = "other"
        }
        #expect(AccountSwitch(invalid, in: [invalid]) == nil)
    }
}

actor SwitchHost91: TransportDialer {
    let version: UInt32
    private(set) var changes: [BNSetAccountChange] = []

    init(_ version: UInt32) { self.version = version }
    func dial() -> any Transport { Wire(host: self) }

    private func receive(_ request: BNSetAccountChange) -> Int {
        changes.append(request)
        return changes.count
    }

    private struct Wire: Transport {
        let host: SwitchHost91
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
                guard case .setAccountChange(let request) = command.body else {
                    Issue.record("Unexpected fallback command")
                    inbound.continuation.finish()
                    return
                }
                answer.commandResult.commandID = command.commandID
                let index = await host.receive(request)
                if index == 1 { inbound.continuation.finish(); return }
                if index == 2 {
                    answer.commandResult.error.code = .failedPrecondition
                } else {
                    var org = BNOrganization()
                    org.organizationID = request.organizationID
                    org.name = request.organizationName
                    org.createdMs = request.createdMs
                    org.accounts = request.expectedAccounts
                    if index == 3 { org.accounts.swapAt(0, 2) }
                    org.accountChange = request.accountChange
                    answer.commandResult.organization = org
                }
            default: return
            }
            inbound.continuation.yield(try FrameCodec.encode(answer))
        }
    }
}

func ready91(_ client: Connection) async throws -> Int {
    for await event in client.events { if case .state(.ready) = event { break } }
    return try #require(await client.chatActionGeneration)
}

@Test(arguments: [UInt32(1), Limits.protocolVersion])
func a3591_switchRequiresAFreshConfirmationAndAnExactReply(_ version: UInt32) async throws {
    let owner = organization91()
    let policy = try #require(AccountSwitch(owner, in: [owner]))
    let host = SwitchHost91(version)
    let client = Connection(dialer: host, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    let generation = try await ready91(client)
    if version == 1 {
        await #expect(throws: CommandError.self) {
            try await client.setAccountChange(policy, generation: generation)
        }
        #expect(await host.changes.isEmpty)
    } else {
        await #expect(throws: ConnectionError.stopped) {
            try await client.setAccountChange(policy, generation: generation)
        }
        let fresh = try await ready91(client)
        await #expect(throws: ConnectionError.stopped) {
            try await client.setAccountChange(policy, generation: generation)
        }
        #expect(await host.changes == [policy.request])
        for code in [BNErrorCode.failedPrecondition, .internal] {
            do {
                _ = try await client.setAccountChange(policy, generation: fresh)
                Issue.record("An unconfirmed change succeeded")
            } catch let error as CommandError { #expect(error.code == code) }
        }
        let accepted = try await client.setAccountChange(policy, generation: fresh)
        #expect(accepted.accountChange == "manual" && accepted.accounts == owner.accounts)
        #expect(await host.changes == Array(repeating: policy.request, count: 4))
    }
    await client.stop()
}
