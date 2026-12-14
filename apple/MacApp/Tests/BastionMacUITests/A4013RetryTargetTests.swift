import BastionKit
import Foundation
import Testing
@testable import BastionMacUI

@MainActor
private struct Retry4013 {
    let hosts: A1802Hosts
    let model: DashboardModel
    let asks: DashboardAsks
    let row: DashboardAskRow
    let draft: DashboardBuildDraft

    init() throws {
        let hosts = A1802Hosts()
        var work = WorkState()
        work.projects = [
            .with { $0.projectID = "main"; $0.name = "Café"; $0.organizationID = "org"; $0.kind = .git; $0.createdMs = 7 },
            .with { $0.projectID = "other"; $0.name = "Notes"; $0.organizationID = "org"; $0.kind = .git; $0.createdMs = 8 }
        ]
        work.agents = [
            .with { $0.agentID = "codex"; $0.name = "Codex"; $0.kind = .codex },
            .with { $0.agentID = "claude"; $0.name = "Claude"; $0.kind = .claude }
        ]
        hosts.works["home"] = work
        let model = a1802Model(hosts)
        model.registeredApp = { nil }
        let asks = DashboardAsks.of(model)
        asks.defaults = MemoryDefaults()
        asks.chatChoices = { agent, _ in ("model-\(agent)", "effort") }
        let ask = BNAsk.with {
            $0.askID = BastionID.make()
            $0.door = "idea"; $0.sourceID = "idea"; $0.sourceTitle = "Café"
            $0.agent = "codex"; $0.projectID = "main"; $0.note = "Try again"
            $0.state = "failed"; $0.createdMs = 9
        }
        asks.refresh()
        try hosts.answerLast("home", .success(.asks(.with { $0.asks = [ask] }))) {
            if case .listAsks = $0 { true } else { false }
        }
        let row = try #require(asks.rows.first)
        let draft = try #require(asks.retryDraft(for: row))
        self.hosts = hosts
        self.model = model
        self.asks = asks
        self.row = row
        self.draft = draft
    }

    var starts: [BNStartBuild] {
        hosts.commands { if case .startBuild(let start) = $0 { start } else { nil } }.map(\.value)
    }

    func verifyStale() {
        let count = hosts.sent.count
        asks.start(draft)
        #expect(asks.retries[row.id] == .stale)
        #expect(starts.isEmpty && hosts.sent.count == count)
        #expect(asks.defaults.string(forKey: DashboardAsks.projectKey("home")) == nil)
        #expect(asks.defaults.string(forKey: DashboardAsks.agentKey("home")) == nil)
    }
}

@MainActor @Test func a4013_retryRefusesConnectionReplacementReregistrationDuplicateMacAndDisconnect() throws {
    let replacement = try Retry4013()
    var changed = replacement.hosts.commands
    let link = ObjectIdentifier(replacement.hosts)
    changed.connectionID = { _ in link }
    DashboardCommands.register(changed, for: replacement.model)
    replacement.verifyStale()
    let registered = try Retry4013()
    registered.model.appRegistered()
    registered.verifyStale()
    let duplicate = try Retry4013()
    duplicate.hosts.chips.append(duplicate.hosts.chips[0])
    duplicate.verifyStale()
    let offline = try Retry4013()
    offline.hosts.ready.remove("home")
    offline.verifyStale()
}

@MainActor @Test func a4013_onlyTheReviewedProjectAndAgentCanBeChosenAtStart() throws {
    let changes: [(inout WorkState) -> Void] = [
        { $0.projects[0].createdMs += 1 },
        { $0.projects[0].organizationID = "elsewhere" },
        { $0.projects[0].name = "Cafe\u{301}" },
        { $0.projects[0].kind = .folder },
        { $0.projects[0].chief = true },
        { $0.projects[1].projectID = "main" },
        { $0.agents[0].name = "Another" },
        { $0.agents[0].kind = .acp },
        { $0.agents[0].command = ["another"] },
        { $0.agents[1].agentID = "codex" },
        { $0.agents[1].name = "Codex" }
    ]
    for change in changes {
        let f = try Retry4013()
        var work = try #require(f.hosts.works["home"])
        change(&work)
        f.hosts.works["home"] = work
        f.verifyStale()
    }
}

@MainActor @Test func a4013_duplicateOrReplacedAsksInvalidateTheOpenSheet() throws {
    let changes: [(inout BNAsk) -> Void] = [
        { $0.sourceID = "another" },
        { $0.sourceTitle = "Cafe\u{301}" },
        { $0.door = "x_post" },
        { $0.createdMs += 1 },
        { $0.state = "starting" }
    ]
    for index in 0...changes.count {
        let f = try Retry4013()
        var changed = f.row.ask
        if index < changes.count { changes[index](&changed) }
        let rows = index < changes.count ? [changed] : [changed, f.row.ask]
        f.asks.refresh(again: true)
        try f.hosts.answerLast("home", .success(.asks(.with { $0.asks = rows }))) {
            if case .listAsks = $0 { true } else { false }
        }
        f.verifyStale()
        #expect(f.asks.retryDraft(for: f.row) == nil)
    }
}

@MainActor @Test func a4013_aManualChoiceIsBoundToItsOriginalOptionsEvenWhenTheReplyIsLost() throws {
    let f = try Retry4013()
    var selected = f.draft
    try #require(selected.suggestedProject == nil)
    let project = try #require(selected.projects.first { $0.projectID == "other" })
    selected.choose(project)
    selected.agentID = "claude"
    selected.note = "Manual choice"
    f.asks.start(selected)
    f.asks.start(selected)
    try #require(f.starts.count == 1)
    let request = try #require(f.starts.first)
    #expect(request.askID == selected.askID && request.askID != f.row.ask.askID)
    #expect(request.projectID == "other" && request.agent == "claude" && request.model == "model-claude")
    #expect(request.note == selected.note && request.ideaID == f.row.ask.sourceID)
    #expect(f.asks.defaults.string(forKey: DashboardAsks.projectKey("home")) == "other")
    #expect(f.asks.defaults.string(forKey: DashboardAsks.agentKey("home")) == "claude")
    try f.hosts.answerLast("home", .failure(.unexpected)) { if case .startBuild = $0 { true } else { false } }
    f.asks.chatChoices = { _, _ in ("other", "other") }
    f.asks.resend(f.row)
    #expect(f.starts == [request, request])
    #expect(f.asks.builds[f.row.item] == .starting(project: "Notes"))
}
