import Foundation
import Testing
@testable import BastionKit

private func a3621Work() -> WorkState {
    var work = WorkState()
    let owner = organization91()
    work.organizations = [owner]
    let project = BNProject.with { $0.projectID = BastionID.make(); $0.organizationID = owner.organizationID }
    work.projects = [project]
    let space = BNWorkspace.with {
        $0.workspaceID = BastionID.make()
        $0.projectID = project.projectID
        $0.name = "Landing"
        $0.state = .ready
    }
    work.workspaces = [space]
    work.chats = [.with {
        $0.workspaceID = space.workspaceID
        $0.chatID = BastionID.make()
        $0.title = "Check standings"
        $0.agent = "claude"
        $0.continueAtReset = "off"
        $0.state = .limitWait
        $0.lastSeq = 2
        $0.resetsAtMs = 60_000
    }]
    return work
}

@Test func a3621_onlyARealExplicitChangeOfTheSameWaitCanDescribeItsActualSchedule() throws {
    let base = a3621Work()
    let prior = try #require(UsageWait.list(in: base)?.first)
    func notice(_ wait: UsageWait) -> String? {
        wait.restartNotice(now: Date(timeIntervalSince1970: 0), timeZone: .gmt, locale: .init(identifier: "en_US"))
    }
    var next = base
    next.chats[0].continueAtReset = "on"
    let unscheduled = try #require(UsageWait.list(in: next)?.first)
    #expect(unscheduled.confirmsChange(from: prior))
    #expect(notice(unscheduled)?.contains("No restart is scheduled") == true)
    next.chats[0].continuesAtMs = 120_000
    let scheduled = try #require(UsageWait.list(in: next)?.first)
    #expect(scheduled.confirmsChange(from: prior) && prior.confirmsChange(from: scheduled))
    #expect(notice(scheduled)?.contains("12:02 AM") == true)
    #expect(notice(prior) == "“Check standings” waits for you.")
    #expect(scheduled.restartNotice(now: Date(timeIntervalSince1970: 120), timeZone: .gmt, locale: .current) == nil)
    for edit: (inout WorkState) -> Void in [
        { $0.chats[0].continueAtReset = "" }, { $0.chats[0].lastSeq += 1 }, { $0.chats[0].resetsAtMs += 1 },
        { $0.chats[0].queued += 1 }, { $0.chats[0].chatID = BastionID.make() }, { $0.chats[0].createdMs += 1 },
        { $0.chats[0].title = "Renamed" }, { $0.workspaces[0].createdMs += 1 }, { $0.chats[0].pendingApprovals = 1 }
    ] {
        var changed = next
        edit(&changed)
        let value = try #require(UsageWait.list(in: changed)?.first)
        #expect(!value.confirmsChange(from: prior))
    }
    next.chats[0].continuesAtMs = .max
    #expect(UsageWait.list(in: next)?.first.flatMap(notice) == nil)
}

private struct A3621Wire: TransportDialer, Transport {
    let commands = AsyncStream<BNCommand>.makeStream()
    let inbound = AsyncStream<Data>.makeStream()

    func dial() -> any Transport { self }
    func close() async { inbound.continuation.finish(); commands.continuation.finish() }

    func receive() async -> Data? {
        var stream = inbound.stream.makeAsyncIterator()
        return await stream.next()
    }

    func send(_ frame: Data) async throws {
        guard case .message(let packet) = try FrameCodec.decodeFromClient(frame) else { return }
        var answer = BNHostMessage()
        switch packet.body {
        case .hello: answer.welcome.protocol = Limits.protocolVersion
        case .ping(let ping): answer.pong.nonce = ping.nonce
        case .command(let command): commands.continuation.yield(command); return
        default: return
        }
        inbound.continuation.yield(try FrameCodec.encode(answer))
    }
}

@MainActor @Test(arguments: ["event first", "reply first", "refused", "hidden", "stale", "reconnected", "cancelled"])
func a3621_aReplyAndTheMatchingStreamAreBothRequired(_ scenario: String) async throws {
    let wire = A3621Wire()
    let client = Connection(dialer: wire, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    _ = try await ready91(client)
    defer { Task { await client.stop() } }
    var work = a3621Work()
    let before = try #require(UsageWait.list(in: work)?.first)
    let choice = UsageWaitAction.Target(hostID: "one", machine: "Studio Mac", connection: client, policy: before)
    work.chats[0].continueAtReset = "on"
    let updated = try #require(UsageWait.list(in: work)?.first)
    let after = UsageWaitAction.Target(hostID: "one", machine: "Studio Mac", connection: client, policy: updated,
                                       revision: scenario == "stale" ? 1 : nil)
    let action = UsageWaitAction()
    try #require(await action.prepare(choice) { choice })
    var current: UsageWaitAction.Target? = choice
    let send = Task { @MainActor in await action.confirm { current } }
    var commands = wire.commands.stream.makeAsyncIterator()
    let received = await commands.next()
    let command = try #require(received)
    #expect(command.body == .checkedChatAction(before.request))
    let early = scenario != "reply first" && scenario != "reconnected"
    if early {
        current = after
        action.updated(after)
        #expect(action.confirmed == nil)
        if scenario == "hidden" { action.updated(nil) }
        if scenario == "cancelled" { send.cancel() }
    }
    var answer = BNHostMessage()
    answer.commandResult.commandID = command.commandID
    if scenario == "refused" { answer.commandResult.error.code = .failedPrecondition }
    else { answer.commandResult.done = BNDone() }
    wire.inbound.continuation.yield(try FrameCodec.encode(answer))
    await send.value
    if !early {
        #expect(action.confirmed == nil && action.busy)
        if scenario == "reconnected" { await client.stop() }
        current = after
        action.updated(after)
    }
    if scenario == "event first" || scenario == "reply first" {
        let end = ContinuousClock.now.advanced(by: .seconds(5))
        while action.confirmed == nil && ContinuousClock.now < end { await Task.yield() }
        #expect(action.confirmed == after)
        action.updated(choice)
        #expect(action.confirmed == nil)
    } else {
        #expect(action.confirmed == nil && !action.busy)
    }
}
