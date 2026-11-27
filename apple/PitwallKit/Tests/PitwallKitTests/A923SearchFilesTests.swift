import Foundation
import Testing

@testable import PitwallKit

// Tests of card A923: `Connection.searchFiles` (CONTRACTS-9.md 1.1 and
// section 3) against a host in memory that the test scripts, as the tests
// of card A35 script theirs.

private let workspaceID = "5b1c8d2e-7f3a-4c4d-9e5f-0a1b2c3d4e5f"
private let fast = ConnectionTiming(pingInterval: 30, handshakeTimeout: 5, probeTimeout: 0.2, reconnectDelays: [0])

/// A host in memory of protocol `version`: the handshake, the pings, the
/// `host` stream, and what the test set as the answer of each command.
private actor SearchHost {
    private struct Link {
        var queue: [Data?] = []
        var waiter: CheckedContinuation<Data?, Never>?
        var open = true
    }

    let version: UInt32
    private var links: [Int: Link] = [:]
    private var newest = 0
    private(set) var commands: [PWCommand] = []
    private var answer: @Sendable (PWCommand) -> PWCommandResult.OneOf_Result? = { _ in nil }

    init(version: UInt32) {
        self.version = version
    }

    func set(answer: @escaping @Sendable (PWCommand) -> PWCommandResult.OneOf_Result?) { self.answer = answer }

    func accept() -> Int {
        newest += 1
        links[newest] = Link()
        return newest
    }

    func next(_ link: Int) async -> Data? {
        if links[link]?.queue.isEmpty == false { return links[link]?.queue.removeFirst() ?? nil }
        guard links[link]?.open == true else { return nil }
        return await withCheckedContinuation { links[link]?.waiter = $0 }
    }

    private func push(_ link: Int, _ frame: Data?) {
        if let waiter = links[link]?.waiter {
            links[link]?.waiter = nil
            waiter.resume(returning: frame)
        } else {
            links[link]?.queue.append(frame)
        }
    }

    func cut(_ link: Int) {
        guard links[link]?.open == true else { return }
        links[link]?.open = false
        push(link, nil)
    }

    func received(_ link: Int, _ frame: Data) throws {
        guard links[link]?.open == true else { throw TransportError.notConnected("cut") }
        guard case .message(let message)? = try? FrameCodec.decodeFromClient(frame) else { return }
        var reply = PWHostMessage()
        switch message.body {
        case .hello:
            reply.welcome.protocol = version
        case .ping(let ping):
            reply.pong.nonce = ping.nonce
        case .subscribe(let subscribe):
            guard subscribe.stream == "host" else { return }
            reply.resumeReset.handle = subscribe.handle
            reply.resumeReset.reason = .snapshotOnly
            reply.resumeReset.host.seq = 0
        case .command(let command):
            commands.append(command)
            reply.commandResult.commandID = command.commandID
            reply.commandResult.result = answer(command) ?? .done(PWDone())
        case .unsubscribe, .pairRequest, .keyProof, .pairCancel, .talkAudio, .speedEcho, nil:
            return
        }
        if let frame = try? FrameCodec.encode(reply) { push(link, frame) }
    }
}

private struct SearchDialer: TransportDialer {
    let host: SearchHost
    func dial() async throws -> any Transport { SearchTransport(host: host, link: await host.accept()) }
}

private struct SearchTransport: Transport {
    let host: SearchHost
    let link: Int
    func send(_ frame: Data) async throws { try await host.received(link, frame) }
    func receive() async throws -> Data? { await host.next(link) }
    func close() async { await host.cut(link) }
}

/// A connection to `host`, ready.
private func ready(_ host: SearchHost) async throws -> Connection {
    let connection = Connection(dialer: SearchDialer(host: host), credentials: Credentials(deviceID: "d", token: "t", build: "b"), timing: fast)
    await connection.start()
    let deadline = ContinuousClock.now + .seconds(10)
    while await connection.connectionVersion == nil {
        guard ContinuousClock.now < deadline else {
            Issue.record("the connection was not ready in 10 seconds")
            throw CancellationError()
        }
        try await Task.sleep(for: .milliseconds(5))
    }
    return connection
}

/// The answer of a host for one file with two lines, the second with a
/// match after a character of two bytes.
private func sampleResults() -> PWSearchResults {
    var first = PWSearchLine()
    first.line = 15
    first.text = "export function competitionRank(value: number) {"
    var range = PWSearchRange()
    range.start = 16
    range.end = 31
    first.ranges = [range]
    var second = PWSearchLine()
    second.line = 29
    second.text = "é competitionRank"
    var accented = PWSearchRange()
    accented.start = 3
    accented.end = 18
    second.ranges = [accented]
    second.cut = true
    var file = PWSearchFile()
    file.path = "web/lib/scoring/score-fight.ts"
    file.lines = [first, second]
    var results = PWSearchResults()
    results.files = [file]
    results.matchCount = 2
    results.lineCount = 2
    results.fileCount = 1
    results.complete = true
    return results
}

@Test func a923_searchFilesSendsTheWorkspaceAndTheQueryAsTypedAndReadsTheResults() async throws {
    let host = SearchHost(version: 2)
    let expected = sampleResults()
    await host.set { command in
        guard case .searchFiles = command.body else { return nil }
        return .searchResults(expected)
    }
    let connection = try await ready(host)
    let results = try await connection.searchFiles(workspaceID: workspaceID, query: "  competitionRank ")

    // The query goes as typed: the host trims it (1.1 rule 1).
    let sent = await host.commands.compactMap { command -> PWSearchFiles? in
        if case .searchFiles(let search) = command.body { return search }
        return nil
    }
    #expect(sent.count == 1)
    #expect(sent.first?.workspaceID == workspaceID && sent.first?.query == "  competitionRank ")
    #expect(results == expected)
    #expect(results.files.first?.lines.map(\.line) == [15, 29])
    #expect(results.files.first?.lines.last?.cut == true && results.files.first?.lines.last?.ranges.first?.start == 3)
    await connection.stop()
}

@Test func a923_anErrorOfTheHostIsThrownWithItsCodeAndText() async throws {
    let host = SearchHost(version: 2)
    await host.set { command in
        guard case .searchFiles = command.body else { return nil }
        var error = PWError()
        error.code = .toolFailed
        error.message = "git could not search"
        return .error(error)
    }
    let connection = try await ready(host)
    await #expect(throws: CommandError(code: .toolFailed, message: "git could not search")) {
        try await connection.searchFiles(workspaceID: workspaceID, query: "rank")
    }
    // A result of another kind is an error too, never an empty search.
    await host.set { _ in .done(PWDone()) }
    await #expect(throws: CommandError.self) {
        try await connection.searchFiles(workspaceID: workspaceID, query: "rank")
    }
    await connection.stop()
}

@Test func a923_onAHostOfProtocolOneNothingIsSent() async throws {
    let host = SearchHost(version: 1)
    let connection = try await ready(host)
    #expect(await connection.connectionVersion == 1)
    await #expect(throws: CommandError(code: .invalidArgument, message: "This command needs protocol 2.")) {
        try await connection.searchFiles(workspaceID: workspaceID, query: "rank")
    }
    #expect(await host.commands.isEmpty)
    await connection.stop()
}
