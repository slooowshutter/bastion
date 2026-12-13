import BastionKit
import Testing
@testable import BastionMacUI

@MainActor
private func retrySetup(_ hosts: A1802Hosts, door: String) throws -> (DashboardAsks, DashboardAskRow) {
    var work = WorkState()
    work.projects = [.with { $0.projectID = "project"; $0.name = "The Project" }]
    work.agents = [.with { $0.agentID = "codex" }]
    hosts.works["home"] = work
    let asks = DashboardAsks.of(a1802Model(hosts))
    asks.defaults = MemoryDefaults()
    asks.chatChoices = { _, _ in ("model", "effort") }
    let ask = BNAsk.with {
        $0.askID = BastionID.make()
        $0.door = door
        $0.sourceID = "source"
        $0.sourceTitle = "Make this"
        $0.projectID = "project"
        $0.agent = "codex"
        $0.note = "Try red"
        $0.state = "failed"
    }
    asks.refresh()
    try hosts.answerLast("home", .success(.asks(.with { $0.asks = [ask] }))) {
        if case .listAsks = $0 { true } else { false }
    }
    return (asks, try #require(asks.rows.first))
}

@MainActor
private func starts(_ hosts: A1802Hosts) -> [(hostID: String, value: BNStartBuild)] {
    hosts.commands { if case .startBuild(let start) = $0 { start } else { nil } }
}

@MainActor @Test(arguments: ["x_post", "idea"])
func a3126_retryRestoresChoicesAndUsesOneIDAfterALostReply(_ door: String) throws {
    let hosts = A1802Hosts()
    let (asks, row) = try retrySetup(hosts, door: door)
    let draft = try #require(asks.retryDraft(for: row))
    #expect(starts(hosts).isEmpty)
    #expect(draft.askID != row.ask.askID && draft.note == row.ask.note)
    #expect(draft.projectID == row.ask.projectID && draft.agentID == row.ask.agent)
    asks.start(draft)
    asks.start(draft)
    #expect(starts(hosts).map(\.hostID) == ["home"])
    let first = try #require(starts(hosts).first?.value)
    #expect(first.askID == draft.askID)
    #expect(first.note == row.ask.note && first.model == "model" && first.effort == "effort")
    #expect((row.isPost ? first.xPostID : first.ideaID) == row.ask.sourceID)
    try hosts.answerLast("home", .failure(.unexpected)) { if case .startBuild = $0 { true } else { false } }
    #expect(asks.retryDraft(for: row) == nil)
    asks.chatChoices = { _, _ in ("changed", "changed") }
    asks.resend(row)
    asks.resend(row)
    #expect(starts(hosts).map(\.value) == [first, first])
    var confirmed = row.ask
    confirmed.askID = first.askID
    confirmed.state = "starting"
    try hosts.answerLast("home", .success(.ask(confirmed))) {
        if case .startBuild = $0 { true } else { false }
    }
    asks.start(draft)
    #expect(starts(hosts).count == 2 && asks.retries[row.id] == .sent)
}

@MainActor @Test
func a3126_retryRejectsStaleAndUnknownSources() throws {
    let hosts = A1802Hosts()
    let (asks, row) = try retrySetup(hosts, door: "idea")
    let draft = try #require(asks.retryDraft(for: row))
    hosts.ready.remove("home")
    asks.start(draft)
    #expect(asks.retries[row.id] == .stale)
    hosts.ready.insert("home")
    hosts.works["home"]?.projects = []
    asks.start(draft)
    #expect(starts(hosts).isEmpty)
    #expect(asks.retryDraft(for: row)?.canStart == false)
    let (other, invalid) = try retrySetup(hosts, door: "unknown")
    #expect(other.retryDraft(for: invalid) == nil)
}

@MainActor @Test
func a3126_refreshSettlesUnconfirmedRetryOnlyForTheRightBuild() throws {
    let hosts = A1802Hosts()
    let (asks, row) = try retrySetup(hosts, door: "x_post")
    let draft = try #require(asks.retryDraft(for: row))
    asks.start(draft)
    var reply = row.ask
    reply.askID = draft.askID
    reply.sourceID = "unrelated"
    reply.state = "starting"
    try hosts.answerLast("home", .success(.ask(reply))) { if case .startBuild = $0 { true } else { false } }
    guard case .unconfirmed = asks.retries[row.id] else {
        Issue.record("A different post cannot confirm the retry")
        return
    }
    asks.refresh(again: true)
    reply.sourceID = row.ask.sourceID
    try hosts.answerLast("home", .success(.asks(.with { $0.asks = [reply, row.ask] }))) {
        if case .listAsks = $0 { true } else { false }
    }
    #expect(asks.retries[row.id] == .sent)
    asks.resend(row)
    #expect(starts(hosts).count == 1)
}
