import Foundation
import Testing

@testable import BastionKit

// Tests of card A28d: the merge, the details and the refresh of the pull
// request of a workspace, as BastionKit sends them (CONTRACTS-6.md 5.7),
// against a scripted host.

private let workspaceID = "5b1c8d2e-7f3a-4c4d-9e5f-0a1b2c3d4e5f"
private let fast = ConnectionTiming(pingInterval: 30, handshakeTimeout: 5, probeTimeout: 0.2, reconnectDelays: [0])

/// A host in memory: the handshake, the pings, and what the test set as the
/// answer of each command. It keeps every command that it got.
private actor PullHost {
    private var queue: [Data?] = []
    private var waiter: CheckedContinuation<Data?, Never>?
    private var open = true
    private(set) var commands: [BNCommand] = []
    private var answer: @Sendable (BNCommand) -> BNCommandResult.OneOf_Result? = { _ in nil }

    func set(answer: @escaping @Sendable (BNCommand) -> BNCommandResult.OneOf_Result?) { self.answer = answer }

    func next() async -> Data? {
        if !queue.isEmpty { return queue.removeFirst() }
        guard open else { return nil }
        return await withCheckedContinuation { waiter = $0 }
    }

    private func push(_ frame: Data?) {
        if let waiter {
            self.waiter = nil
            waiter.resume(returning: frame)
        } else {
            queue.append(frame)
        }
    }

    func close() {
        guard open else { return }
        open = false
        push(nil)
    }

    func received(_ frame: Data) throws {
        guard open else { throw TransportError.notConnected("closed") }
        guard case .message(let message)? = try? FrameCodec.decodeFromClient(frame) else { return }
        var reply = BNHostMessage()
        switch message.body {
        case .hello:
            reply.welcome.protocol = 2
        case .ping(let ping):
            reply.pong.nonce = ping.nonce
        case .command(let command):
            commands.append(command)
            reply.commandResult.commandID = command.commandID
            reply.commandResult.result = answer(command) ?? .done(BNDone())
        default:
            return
        }
        if let frame = try? FrameCodec.encode(reply) { push(frame) }
    }
}

private struct PullDialer: TransportDialer {
    let host: PullHost
    func dial() async throws -> any Transport { PullTransport(host: host) }
}

private struct PullTransport: Transport {
    let host: PullHost
    func send(_ frame: Data) async throws { try await host.received(frame) }
    func receive() async throws -> Data? { await host.next() }
    func close() async { await host.close() }
}

private func connected(_ host: PullHost) async -> Connection {
    let connection = Connection(dialer: PullDialer(host: host), credentials: Credentials(deviceID: "d", token: "t", build: "b"), timing: fast)
    await connection.start()
    return connection
}

private func pullRequest(_ number: UInt32, _ state: BNPullRequestState) -> BNPullRequest {
    var pullRequest = BNPullRequest()
    pullRequest.number = number
    pullRequest.state = state
    pullRequest.url = "https://github.com/acme/app/pull/\(number)"
    return pullRequest
}

private func refusal(_ message: String) -> BNCommandResult.OneOf_Result {
    var error = BNError()
    error.code = .failedPrecondition
    error.message = message
    return .error(error)
}

@Test func a28d_aMergeSendsTheMethodAndGivesThePullRequestReadBack() async throws {
    let host = PullHost()
    await host.set(answer: { command in
        guard case .mergePullRequest(let merge)? = command.body else { return nil }
        if merge.method == .rebase { return refusal("a check of the pull request failed or still runs") }
        return .pullRequest(pullRequest(12, .merged))
    })
    let connection = await connected(host)

    let merged = try await connection.mergePullRequest(workspaceID: workspaceID, method: .squash)
    #expect(merged.number == 12 && merged.state == .merged)
    try await connection.mergePullRequest(workspaceID: workspaceID, method: .merge)

    // The refusal of the host, with its code and its fixed text.
    await #expect(throws: CommandError(code: .failedPrecondition, message: "a check of the pull request failed or still runs")) {
        try await connection.mergePullRequest(workspaceID: workspaceID, method: .rebase)
    }
    let sent = await host.commands.compactMap { if case .mergePullRequest(let merge)? = $0.body { merge } else { nil } }
    #expect(sent.map(\.method) == [.squash, .merge, .rebase])
    #expect(sent.allSatisfy { $0.workspaceID == workspaceID })
    // Each merge is its own command: the host stores the answer of each ID.
    let ids = await host.commands.map(\.commandID)
    #expect(Set(ids).count == ids.count)
    await connection.stop()
}

@Test func a28d_theDetailsHoldTheBodyCommentsReviewsAndChecks() async throws {
    let host = PullHost()
    await host.set(answer: { command in
        guard case .readPullRequest(let read)? = command.body, read.workspaceID == workspaceID else { return nil }
        var details = BNPullRequestDetails()
        var open = pullRequest(12, .open)
        var check = BNCheck()
        check.name = "CI / test"
        check.state = .failed
        open.checks = [check]
        open.checksFailed = 1
        open.reviewDecision = "CHANGES_REQUESTED"
        details.pullRequest = open
        details.title = "Merge from the app"
        details.body = "## What"
        var comment = BNPullRequestComment()
        comment.author = "ana"
        comment.body = "Looks good."
        comment.createdAt = "2026-12-05T10:00:00Z"
        details.comments = [comment]
        var review = BNPullRequestReview()
        review.author = "ana"
        review.state = "CHANGES_REQUESTED"
        details.reviews = [review]
        details.cut = true
        return .pullRequestDetails(details)
    })
    let connection = await connected(host)

    let details = try await connection.readPullRequest(workspaceID: workspaceID)
    #expect(details.hasPullRequest && details.pullRequest.number == 12)
    #expect(details.pullRequest.checksFailed == 1 && details.pullRequest.checks.map(\.name) == ["CI / test"])
    #expect(details.pullRequest.reviewDecision == "CHANGES_REQUESTED")
    #expect(details.title == "Merge from the app" && details.body == "## What" && details.cut)
    #expect(details.comments.map(\.author) == ["ana"] && details.comments.first?.createdAt == "2026-12-05T10:00:00Z")
    #expect(details.reviews.map(\.state) == ["CHANGES_REQUESTED"])

    // A branch with no pull request: an answer with none.
    await host.set(answer: { _ in .pullRequestDetails(BNPullRequestDetails()) })
    #expect(try await connection.readPullRequest(workspaceID: workspaceID).hasPullRequest == false)

    // Another kind of answer is no answer.
    await host.set(answer: { _ in .pullRequest(BNPullRequest()) })
    await #expect(throws: (any Error).self) { try await connection.readPullRequest(workspaceID: workspaceID) }
    await connection.stop()
}

@Test func a28d_aRefreshGivesThePullRequestOrNilWhenTheBranchHasNone() async throws {
    let host = PullHost()
    await host.set(answer: { command in
        guard case .refreshPullRequest(let refresh)? = command.body else { return nil }
        return refresh.workspaceID == workspaceID ? .pullRequest(pullRequest(7, .draft)) : .done(BNDone())
    })
    let connection = await connected(host)

    let fresh = try await connection.refreshPullRequest(workspaceID: workspaceID)
    #expect(fresh?.number == 7 && fresh?.state == .draft)
    #expect(try await connection.refreshPullRequest(workspaceID: "another") == nil)
    let asked = await host.commands.compactMap { if case .refreshPullRequest(let refresh)? = $0.body { refresh.workspaceID } else { nil } }
    #expect(asked == [workspaceID, "another"])
    await connection.stop()
}
