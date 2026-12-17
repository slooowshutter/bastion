import Testing
@testable import BastionKit

private let a4558Found = DashboardAgentCheck.found(version: "1.2", login: nil)

@Test func a4558_planKeepsDirectionAndOriginalChecksThroughEdits() throws {
    let ids = ["claude", "codex", "opencode", "antigravity"]
    let first = DashboardCheckMac(id: "a", name: "Home", checks: Dictionary(uniqueKeysWithValues: ids.reversed().map { ($0, a4558Found) }))
    let second = DashboardCheckMac(id: "b", name: "Studio", checks: Dictionary(uniqueKeysWithValues: ids.map { ($0, .missing) }))
    var plan = try #require(AgentSetupPlan(first: first, second: second))
    #expect(plan.steps.map(\.id) == ids)
    #expect(plan.steps.allSatisfy { !$0.command.isEmpty && $0.command == AgentInstall.commands[$0.id] })
    #expect(AgentSetupPlan(first: second, second: first)?.steps == [])

    let original = plan
    plan.move("claude", up: true)
    plan.move("antigravity", up: false)
    plan.move("unknown", up: false)
    plan.restore("claude")
    plan.skip("unknown")
    #expect(plan == original)

    plan.move("opencode", up: true)
    plan.move("codex", up: false)
    #expect(plan.steps.map(\.id) == ["claude", "opencode", "antigravity", "codex"])
    plan.skip("claude")
    plan.skip("claude")
    plan.move("claude", up: false)
    plan.skip("codex")
    #expect(plan.steps.map(\.id) == ["opencode", "antigravity"])
    #expect(plan.skipped.map(\.id) == ["claude", "codex"])
    plan.restore("codex")
    plan.restore("codex")
    plan.restore("claude")
    #expect(plan.steps.map(\.id) == ["opencode", "antigravity", "codex", "claude"])
    #expect(plan.skipped.isEmpty)
    #expect(plan.first == first && plan.second == second)
}

@Test func a4558_rejectsUnidentifiedOrIndistinguishableMachines() {
    let first = DashboardCheckMac(id: "a", name: "Home", checks: [:])
    for (id, name) in [("a", "Studio"), ("", "Studio"), ("a b", "Studio"), ("b", "  "), ("b", "HómE ")] {
        let second = DashboardCheckMac(id: id, name: name, checks: [:])
        #expect(AgentSetupPlan(first: first, second: second) == nil)
        #expect(AgentSetupPlan(first: second, second: first) == nil)
    }
}

@Test func a4558_usesOnlyVerifiedInstallationGapsAndBuiltInCommands() throws {
    var agents = AgentSamples.agents
    agents[0].name = "Host instructions"
    agents[0].command = ["host-provided-program"]
    var reports = AgentSamples.statuses
    reports["claude"]?.found = false
    reports["codex"]?.found = false
    reports["opencode"]?.version = "99.0"
    reports["codex-local"]?.found = false
    let home = DashboardCheckMac(id: "a", name: "Home", agents: agents, statuses: AgentSamples.statuses)
    let studio = DashboardCheckMac(id: "b", name: "Studio", agents: agents + [agents[1]], statuses: reports)
    let plan = try #require(AgentSetupPlan(first: home, second: studio))
    #expect(plan.steps.map(\.name) == ["Claude Code"])
    #expect(plan.steps.first?.command == AgentInstall.commands["claude"])
    #expect(plan.loggedOut.isEmpty)

    let incomplete = DashboardCheckMac(id: "c", name: "Office", checks: [
        "claude": .unchecked, "opencode": .unknown, "antigravity": .unregistered,
        "codex": .ambiguous, "custom": .missing
    ])
    let source = DashboardCheckMac(id: "d", name: "Desk", checks: [
        "claude": a4558Found, "opencode": a4558Found, "antigravity": a4558Found,
        "codex": a4558Found, "custom": a4558Found
    ])
    #expect(AgentSetupPlan(first: source, second: incomplete)?.steps == [])
    #expect(AgentSetupPlan(first: incomplete, second: studio)?.steps == [])
}

@Test func a4558_onlyTheTargetCodexLoginCountsEvenWithoutAComparableVersion() throws {
    let signedOut = DashboardAgentCheck.found(version: nil, login: .loggedOut)
    let studio = DashboardCheckMac(id: "b", name: "Studio", checks: [
        "codex": signedOut, "claude": signedOut, "codex-local": signedOut
    ])
    let statuses: [DashboardAgentCheck] = [.found(version: "1", login: .loggedIn), .unchecked, .missing, signedOut]
    for status in statuses {
        let home = DashboardCheckMac(id: "a", name: "Home", checks: ["codex": status])
        let plan = try #require(AgentSetupPlan(first: home, second: studio))
        #expect(plan.loggedOut == ["Codex"])
        #expect(plan.steps.isEmpty)
    }
    let absent = DashboardCheckMac(id: "a", name: "Home", checks: [:])
    #expect(AgentSetupPlan(first: absent, second: studio)?.loggedOut == ["Codex"])
    let unknown = DashboardCheckMac(id: "a", name: "Home", checks: ["codex": .found(version: "1", login: .unknown)])
    #expect(AgentSetupPlan(first: studio, second: unknown)?.loggedOut == [])
}

@MainActor @Test func a4558_onlyTheTargetWorkspaceWarningFollowsTheStep() throws {
    var work = WorkState()
    let project = BastionID.make(), space = BastionID.make()
    work.agents = AgentSamples.agents
    work.projects = [.with {
        $0.projectID = project
        $0.kind = .git
        $0.createdMs = 1
        $0.name = "Atlas"
    }]
    work.workspaces = [.with {
        $0.workspaceID = space
        $0.projectID = project
        $0.name = "Settings"
        $0.state = .ready
        $0.createdMs = 2
    }]
    work.chats = [.with {
        $0.chatID = BastionID.make()
        $0.workspaceID = space
        $0.agent = "codex"
        $0.state = .idle
        $0.createdMs = 3
    }]
    let first = DashboardCheckMac(id: "a", name: "Home", checks: ["codex": a4558Found])
    let second = DashboardCheckMac(id: "b", name: "Studio", checks: ["codex": .missing]).withWorkspaceWarnings(in: work)
    var plan = try #require(AgentSetupPlan(first: first, second: second))
    let warning = try #require(second.workspaceWarnings["codex"])
    plan.skip("codex")
    #expect(plan.skipped.first?.warning == warning)
    plan.restore("codex")
    #expect(plan.steps.first?.warning == warning)
}
