import Foundation
import Testing
@testable import BastionKit

private actor MergeReviewWire: TransportDialer, Transport {
    let identity = BastionID.make()
    let version: UInt32
    private let input = AsyncStream<Data>.makeStream()
    private var answer: BNCommandResult.OneOf_Result?
    private(set) var bodies: [BNCommand.OneOf_Body] = []

    init(_ version: UInt32) { self.version = version }
    func reply(_ value: BNCommandResult.OneOf_Result?) { answer = value }
    func dial() -> any Transport { self }
    func receive() async -> Data? {
        var next = input.stream.makeAsyncIterator()
        return await next.next()
    }
    func close() { input.continuation.finish() }

    func send(_ frame: Data) throws {
        guard case .message(let packet) = try FrameCodec.decodeFromClient(frame) else { return }
        var result = BNHostMessage()
        switch packet.body {
        case .hello:
            result.welcome.protocol = version
            result.welcome.hostID = identity
        case .ping(let ping): result.pong.nonce = ping.nonce
        case .command(let command):
            if let body = command.body { bodies.append(body) }
            guard let answer else { close(); return }
            result.commandResult.commandID = command.commandID
            result.commandResult.result = answer
        default: return
        }
        input.continuation.yield(try FrameCodec.encode(result))
    }
}

@Test(arguments: [UInt32(1), Limits.protocolVersion])
func a4200_checkTheReviewedPullAndNeverSubmitOnANewConnection(_ version: UInt32) async throws {
    let wire = MergeReviewWire(version)
    let client = Connection(dialer: wire, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    defer { Task { await client.stop() } }
    let generation = try await ready91(client)
    let request = BNPreparePullMerge.with {
        $0.workspaceID = BastionID.make()
        $0.workspaceCreatedMs = 2
        $0.number = 19
    }
    let target = BNPullMergeTarget.with {
        $0.workspaceID = request.workspaceID
        $0.workspaceCreatedMs = request.workspaceCreatedMs
        $0.number = request.number
        $0.projectID = BastionID.make()
        $0.organizationID = BastionID.make()
        $0.gitLoginID = BastionID.make()
        $0.projectCreatedMs = 1
        $0.repo = "studio/calendar"
        $0.branch = "fix/weekday"
        $0.base = "develop"
        $0.head = String(repeating: "a1", count: 20)
    }
    func prepare() async throws -> BNPullMergeTarget {
        try await client.preparePullMerge(request, generation: generation, expectedHostID: wire.identity)
    }
    func confirm(_ value: BNPullMergeTarget, _ method: BNMergeMethod = .rebase) async throws -> BNPullRequest {
        try await client.confirmPullMerge(value, method: method, generation: generation, expectedHostID: wire.identity)
    }
    await #expect(throws: ConnectionError.stopped) {
        try await client.preparePullMerge(request, generation: generation, expectedHostID: BastionID.make())
    }
    await #expect(throws: ConnectionError.stopped) {
        try await client.confirmPullMerge(target, method: .squash, generation: generation - 1, expectedHostID: wire.identity)
    }
    if version == 1 {
        await #expect(throws: CommandError.self) { try await prepare() }
        await #expect(throws: CommandError.self) { try await confirm(target) }
        #expect(await wire.bodies.isEmpty)
        return
    }

    var changed = target
    changed.head = "a1"
    await #expect(throws: CommandError.self) { try await confirm(changed) }
    changed = target
    changed.branch = "main\n--help"
    await #expect(throws: CommandError.self) { try await confirm(changed) }
    await #expect(throws: CommandError.self) { try await confirm(target, .unspecified) }
    #expect(await wire.bodies.isEmpty)

    await wire.reply(.error(.with { $0.code = .failedPrecondition; $0.message = "private host detail" }))
    await #expect(throws: CommandError(code: .failedPrecondition,
        message: "This Mac couldn’t verify the pull request. Check its status and host version.")) { try await prepare() }
    changed = target
    changed.number += 1
    await wire.reply(.pullMergeTarget(changed))
    await #expect(throws: CommandError.self) { try await prepare() }
    await wire.reply(.pullMergeTarget(target))
    let review = try await prepare()
    #expect(review == target)
    #expect(await wire.bodies == Array(repeating: .preparePullMerge(request), count: 3))

    var pull = BNPullRequest()
    pull.number = request.number
    pull.state = .merged
    pull.url = "https://github.com/studio/another/pull/19"
    await wire.reply(.pullRequest(pull))
    await #expect(throws: CommandError.self) { try await confirm(review) }
    pull.url = "https://github.com/studio/calendar/pull/19"
    await wire.reply(.pullRequest(pull))
    let result = try await confirm(review, .squash)
    #expect(result == pull)
    let confirmed = BNConfirmPullMerge.with { $0.target = review; $0.method = .squash }
    #expect(await wire.bodies.last == .confirmPullMerge(confirmed))

    // Simulate a lost response. The submission must not escape to a new connection.
    await wire.reply(nil)
    await #expect(throws: (any Error).self) { try await confirm(review) }
    #expect(await wire.bodies.count == 6)
}
