import Foundation
import Testing
@testable import BastionKit

private func preference73() -> BNPreferClaudeAccount {
    var request = BNPreferClaudeAccount()
    request.organizationID = BastionID.make()
    request.organizationName = "Studio"
    request.expectedAccounts = ["claude", "codex", "claude", "acp", "claude"].enumerated().map { index, kind in
        .with { $0.accountID = BastionID.make(); $0.agent = kind; $0.name = "Account \(index)" }
    }
    request.accountID = request.expectedAccounts[4].accountID
    return request
}

private actor AccountHost73: TransportDialer {
    enum Response { case cut, accepted, stale, refused }
    let version: UInt32
    var replies: [Response]
    private(set) var received: [BNPreferClaudeAccount] = []

    init(_ replies: [Response], version: UInt32 = Limits.protocolVersion) {
        self.version = version
        self.replies = replies
    }

    nonisolated func client() -> Connection {
        Connection(dialer: self, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    }

    func dial() -> any Transport { Wire(host: self) }

    func answer(_ request: BNPreferClaudeAccount) -> Response {
        received.append(request)
        return replies.isEmpty ? .refused : replies.removeFirst()
    }

    struct Wire: Transport {
        let host: AccountHost73
        let inbound = AsyncStream<Data>.makeStream()

        func receive() async throws -> Data? {
            var stream = inbound.stream.makeAsyncIterator()
            return await stream.next()
        }

        func close() async { inbound.continuation.finish() }

        func send(_ frame: Data) async throws {
            guard case .message(let value) = try FrameCodec.decodeFromClient(frame) else { return }
            var answer = BNHostMessage()
            switch value.body {
            case .hello: answer.welcome.protocol = host.version
            case .ping(let ping): answer.pong.nonce = ping.nonce
            case .command(let command):
                answer.commandResult.commandID = command.commandID
                guard case .preferClaudeAccount(let request) = command.body else {
                    Issue.record("Unexpected command")
                    inbound.continuation.finish()
                    return
                }
                let mode = await host.answer(request)
                switch mode {
                case .cut: inbound.continuation.finish(); return
                case .refused: answer.commandResult.error.code = .failedPrecondition
                case .accepted, .stale:
                    var org = BNOrganization()
                    org.organizationID = request.organizationID
                    org.name = request.organizationName
                    let a = request.expectedAccounts
                    org.accounts = mode == .stale ? a : [a[4], a[1], a[0], a[3], a[2]]
                    answer.commandResult.organization = org
                }
            default: return
            }
            inbound.continuation.yield(try FrameCodec.encode(answer))
        }
    }
}

private func ready73(_ connection: Connection) async throws -> Int {
    for await event in connection.events { if case .state(.ready) = event { break } }
    return try #require(await connection.chatActionGeneration)
}

@Test func a3573_onlyAnExplicitPickOnTheVerifiedMacCanChangeAccountOrder() async throws {
    let host = AccountHost73([.cut, .accepted, .stale, .refused])
    let client = host.client()
    await client.start()
    let first = try await ready73(client)
    let request = preference73()
    await #expect(throws: ConnectionError.stopped) {
        try await client.preferClaudeAccount(request, generation: first)
    }
    let fresh = try await ready73(client)
    await #expect(throws: ConnectionError.stopped) {
        try await client.preferClaudeAccount(request, generation: first)
    }
    let order = try await client.preferClaudeAccount(request, generation: fresh)
    #expect(order.accounts.map(\.name) == [4, 1, 0, 3, 2].map { "Account \($0)" })
    #expect(await host.received == [request, request])
    for code in [BNErrorCode.internal, .failedPrecondition] {
        do {
            _ = try await client.preferClaudeAccount(request, generation: fresh)
            Issue.record("An unconfirmed order succeeded")
        } catch let error as CommandError { #expect(error.code == code) }
    }
    #expect(await host.received.count == 4)
    await client.stop()
}

@Test func a3573_badIdentityOrLegacyHostNeverGetsAWrite() async throws {
    let request = preference73()
    for version in [1, Limits.protocolVersion] {
        let host = AccountHost73([], version: version)
        let client = host.client()
        await client.start()
        let current = try await ready73(client)
        var duplicate = request
        duplicate.expectedAccounts[0] = request.expectedAccounts[4]
        var other = request
        other.accountID = request.expectedAccounts[1].accountID
        var renamed = request
        renamed.expectedAccounts[2].name = "Account 0"
        for candidate in version == 1 ? [request] : [duplicate, other, renamed] {
            await #expect(throws: CommandError.self) {
                try await client.preferClaudeAccount(candidate, generation: current)
            }
        }
        #expect(await host.received.isEmpty)
        await client.stop()
    }
}
