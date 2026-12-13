import Foundation
import Testing
@testable import BastionKit

private func waiting97() -> WorkState {
    var work = WorkState()
    let owner = organization91()
    work.organizations = [owner]
    let project = BNProject.with { $0.projectID = BastionID.make(); $0.organizationID = owner.organizationID }
    work.projects = [project]
    let space = BNWorkspace.with {
        $0.workspaceID = BastionID.make()
        $0.projectID = project.projectID
        $0.name = "Valley"
        $0.state = .ready
    }
    work.workspaces = [space]
    work.chats = ["Unknown", "New", "Old"].enumerated().map { index, name in
        .with {
            $0.chatID = BastionID.make()
            $0.workspaceID = space.workspaceID
            $0.title = name
            $0.account = owner.accounts[0].name
            $0.state = .limitWait
            $0.activeMs = [0, 40_000, 10_000][index]
            $0.lastSeq = 10
        }
    }
    work.chats[1].continueAtReset = "off"
    work.chats[2].resetsAtMs = 60_000
    work.chats[2].continuesAtMs = 120_000
    return work
}

@Test func a3597_onlyVerifiedOwnerChatsShowTheirObservedScheduleAndPreference() throws {
    var work = waiting97()
    let rows = try #require(UsageWait.list(in: work))
    #expect(rows.map(\.title) == ["Old", "New", "Unknown"])
    #expect(rows.map(\.automatic) == [true, false, true])
    #expect(rows.allSatisfy { $0.canChange })
    #expect(UsageWait.summary(rows) == "3 chats wait for a reset. 1 automatic restart is scheduled.")
    let detail = rows.map { $0.detail(now: Date(timeIntervalSince1970: 0), timeZone: .gmt, locale: .init(identifier: "en_US")) }
    #expect(detail[0].contains("12:01 AM") && detail[0].contains("12:02 AM"))
    #expect(detail[1].hasSuffix("Waits for you"))
    #expect(!detail[2].contains("Last active") && detail[2].contains("Reset time unknown"))
    #expect(rows[0].request.action == .continueAtReset(false))
    #expect(rows[1].request.action == .continueAtReset(true))
    #expect(rows[1].request.expected == work.chats[1])
    work.chats[0].state = .idle
    work.chats[1].parentChatID = "parent"
    #expect(UsageWait.list(in: work) == [rows[0]])
    work.workspaces[0].state = .archived
    #expect(UsageWait.list(in: work) == [])
    work.workspaces[0].state = .ready
    work.projects[0].chief = true
    #expect(UsageWait.list(in: work) == [])
}

@Test func a3597_ambiguousRowsNeverGiveAWaitTarget() throws {
    let source = waiting97()
    for change: (inout WorkState) -> Void in [
        { $0.chats.append($0.chats[1]) },
        { $0.workspaces.append($0.workspaces[0]) },
        { $0.projects.removeAll() },
        { $0.organizations.removeAll() },
        { $0.chats[1].continueAtReset = "invalid" }
    ] {
        var work = source
        change(&work)
        #expect(UsageWait.list(in: work) == nil)
    }
    var changed = source
    changed.chats[1].pendingApprovals = 1
    changed.chats[2].lastSeq = 0
    changed.chats[0].chatID = "invalid"
    let rows = try #require(UsageWait.list(in: changed))
    #expect(rows.count == 3 && !rows.contains { $0.canChange })
    var labels = source
    labels.chats[0].title = "  old "
    labels.chats[1].title = "New\u{202e}"
    let unclear = try #require(UsageWait.list(in: labels))
    #expect(unclear.count == 3 && !unclear.contains { $0.canChange })
}

private actor WaitHost97: TransportDialer {
    private(set) var changes: [BNCheckedChatAction] = []

    func dial() -> any Transport { Wire(host: self) }

    private func receive(_ request: BNCheckedChatAction) -> Int {
        changes.append(request)
        return changes.count
    }

    private struct Wire: Transport {
        let host: WaitHost97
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
            case .hello: answer.welcome.protocol = Limits.protocolVersion
            case .ping(let ping): answer.pong.nonce = ping.nonce
            case .command(let command):
                guard case .checkedChatAction(let request) = command.body else {
                    Issue.record("Unexpected fallback command")
                    inbound.continuation.finish()
                    return
                }
                answer.commandResult.commandID = command.commandID
                switch await host.receive(request) {
                case 1: inbound.continuation.finish(); return
                case 2: answer.commandResult.error.code = .failedPrecondition
                default: answer.commandResult.done = BNDone()
                }
            default: return
            }
            inbound.continuation.yield(try FrameCodec.encode(answer))
        }
    }
}

@MainActor @Test func a3597_onlyTheConfirmedWaitChangesAndALostReplyDoesNotReplay() async throws {
    let host = WaitHost97()
    let client = Connection(dialer: host, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    _ = try await ready91(client)
    var work = waiting97()
    let wait = try #require(UsageWait.list(in: work)?.first)
    let target = UsageWaitAction.Target(hostID: "one", machine: "Studio Mac", connection: client, policy: wait)
    let action = UsageWaitAction()
    #expect(await action.prepare(target) { target })
    action.cancel()
    await action.confirm { target }
    work.chats[2].lastSeq += 1
    let changed = try #require(UsageWait.list(in: work)?.first)
    let later = UsageWaitAction.Target(hostID: "one", machine: "Studio Mac", connection: client, policy: changed)
    #expect(await action.prepare(target) { target })
    await action.confirm { later }
    #expect(await host.changes.isEmpty)
    for count in 1...3 {
        #expect(await action.prepare(later) { later })
        await action.confirm { later }
        if count == 1 { _ = try await ready91(client) }
        #expect(action.message != nil)
        #expect(action.busy == (count == 3))
        await action.confirm { later }
        #expect(await host.changes == Array(repeating: changed.request, count: count))
    }
    action.updated(nil)
    #expect(!action.busy && !action.prepared)
    await client.stop()
}
