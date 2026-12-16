import BastionKit
import Testing
@testable import BastionMacUI

@MainActor private struct Build4366 {
    let hosts: A1802Hosts
    let asks: DashboardAsks
    let item: DashboardIdeasItem
    let project = BNProject.with { $0.projectID = "repo"; $0.kind = .git; $0.name = "Journal" }
    let agent = BNAgent.with {
        $0.agentID = "custom"
        $0.name = "Café"
        $0.kind = .codex
        $0.command = ["runner", "Café"]
        $0.env = [.with { $0.name = "FORMAT"; $0.value = "Café" }]
        $0.modelProvider.provider = "Café"
        $0.modelProvider.models = ["Café"]
    }

    init() throws {
        let hosts = A1802Hosts()
        let (ideas, _) = try a1802Read(hosts, posts: [], ideas: [a1802Idea("idea", "Journal", minutesAgo: 1)])
        let model = try #require(hosts.model)
        model.registeredApp = { nil }
        let asks = DashboardAsks.of(model)
        asks.defaults = MemoryDefaults()
        self.hosts = hosts
        self.asks = asks
        item = .idea(try #require(ideas.rows.first))
        var work = WorkState()
        work.projects = [project]
        work.agents = [agent]
        hosts.works["home"] = work
        hosts.sent = []
    }

    var draft: DashboardBuildDraft { asks.draft(for: item) }
    var starts: [BNStartBuild] {
        hosts.commands { if case .startBuild(let start) = $0 { start } else { nil } }.map(\.value)
    }

    func verifyNoStart() {
        #expect(starts.isEmpty)
        #expect(asks.defaults.string(forKey: DashboardAsks.agentKey("home")) == nil)
        #expect(asks.defaults.string(forKey: DashboardAsks.projectKey("home")) == nil)
    }
}

@MainActor @Test func a4366_startRequiresTheExactReviewedAgentAndOneUnambiguousChoice() throws {
    let f = try Build4366()
    let draft = f.draft
    let decomposed = "Cafe\u{301}"
    let changes: [(inout BNAgent) -> Void] = [
        { $0.name = decomposed }, { $0.command[1] = decomposed }, { $0.env[0].value = decomposed },
        { $0.modelProvider.provider = decomposed }, { $0.modelProvider.models[0] = decomposed },
        { $0.env[0].name = "STYLE" }, { $0.kind = .acp }, { $0.flavor = "opencode" }, { $0.builtIn = true },
    ]
    for change in changes {
        var changed = f.agent
        change(&changed)
        f.hosts.works["home"]?.agents = [changed]
        f.asks.start(draft)
        f.verifyNoStart()
    }
    var sameName = f.agent
    sameName.agentID = "other"
    for ambiguous in [[f.agent, sameName], [f.agent, f.agent]] {
        f.hosts.works["home"]?.agents = ambiguous
        #expect(!f.draft.canStart)
        f.asks.start(draft)
        f.verifyNoStart()
    }
    f.hosts.works["home"]?.agents = [sameName]
    f.asks.start(draft)
    f.verifyNoStart()
    f.hosts.works["home"]?.agents = AgentSamples.agents + [f.agent]
    var selected = f.draft
    selected.agentID = f.agent.agentID
    f.asks.start(selected)
    #expect(f.starts.map(\.agent) == ["custom"] && f.draft.agentID == "custom")
}

@MainActor @Test func a4366_onlyAnOriginallyEmptyRegistryCanUseTheLegacyAgent() throws {
    let f = try Build4366()
    f.hosts.works["home"]?.agents = DashboardAsks.agents([], preferred: nil)
    let registered = f.draft
    f.hosts.works["home"]?.agents = []
    f.asks.start(registered)
    f.verifyNoStart()
    f.asks.start(f.draft)
    #expect(f.starts.map(\.agent) == ["claude"])
}

@MainActor @Test func a4366_retryAndUnconfirmedResendNeverRunAReplacement() throws {
    let f = try Build4366()
    let failed = BNAsk.with {
        $0.askID = BastionID.make(); $0.state = "failed"; $0.door = "idea"; $0.sourceID = "idea"
        $0.projectID = f.project.projectID; $0.agent = f.agent.agentID
    }
    f.asks.refresh()
    try f.hosts.answerLast("home", .success(.asks(.with { $0.asks = [failed] }))) {
        if case .listAsks = $0 { true } else { false }
    }
    let row = try #require(f.asks.rows.first)
    let draft = try #require(f.asks.retryDraft(for: row))
    var changed = f.agent
    changed.modelProvider.provider = "Cafe\u{301}"
    f.hosts.works["home"]?.agents = [changed]
    f.asks.start(draft)
    f.verifyNoStart()
    f.hosts.works["home"]?.agents = [f.agent]
    f.asks.start(draft)
    let original = try #require(f.starts.first)
    try f.hosts.answerLast("home", .failure(.unexpected)) { if case .startBuild = $0 { true } else { false } }
    for registry in [[changed], [], [f.agent, f.agent]] {
        f.hosts.works["home"]?.agents = registry
        f.asks.resend(row)
        #expect(f.starts == [original])
    }
    f.hosts.works["home"]?.agents = [f.agent]
    f.asks.resend(row)
    #expect(f.starts == [original, original])
}

@MainActor @Test func a4366_ineligibleNamesDoNotHideTheNamedOrRememberedRepository() throws {
    let f = try Build4366()
    let other = BNProject.with { $0.projectID = "other"; $0.name = "Other"; $0.kind = .git }
    var folder = f.project
    folder.projectID = "folder"
    folder.kind = .folder
    var unknown = folder
    unknown.projectID = "unknown"
    unknown.kind = .UNRECOGNIZED(99)
    f.hosts.works["home"]?.projects = [other, folder, unknown, f.project]
    #expect(f.draft.projects == [other, f.project] && f.draft.projectID == "repo")
    f.asks.defaults.set("repo", forKey: DashboardAsks.projectKey("home"))
    let remembered = f.draft
    #expect(remembered.projectID == "repo" && remembered.suggestedProject == nil)
    var duplicate = f.project
    duplicate.projectID = "second"
    folder.projectID = f.project.projectID
    for conflict in [duplicate, folder] {
        f.hosts.works["home"]?.projects = [f.project, conflict]
        #expect(!f.draft.canStart)
        f.asks.start(remembered)
        #expect(f.starts.isEmpty)
    }
}
