import Testing
@testable import BastionKit

@MainActor @Test func a4524_onlyKnownDifferencesFollowTheDirectionOfThePair() throws {
    let home = DashboardCheckMac(id: "a", name: "Home", agents: AgentSamples.agents, statuses: AgentSamples.statuses)
    var reports = AgentSamples.statuses
    reports["claude"]?.found = false
    reports["codex"]?.version = "9.10"
    reports["codex"]?.login = .loggedIn
    reports["opencode"]?.version = "/untrusted/path"
    let studio = DashboardCheckMac(id: "b", name: "Studio", agents: AgentSamples.agents, statuses: reports)
    let summary = try #require(DashboardCheckRow.setupSummary(from: home, to: studio))
    #expect(summary == """
    Last checks on Studio compared with Home
    Missing · Claude Code
    Version differs · Codex
    Signed in · Codex
    Incomplete checks · OpenCode
    """)
    let swapped = try #require(DashboardCheckRow.setupSummary(from: studio, to: home))
    #expect(swapped.contains("Home compared with Studio"))
    #expect(swapped.contains("Also installed · Claude Code"))
    #expect(swapped.contains("Signed out · Codex"))
    #expect(!swapped.contains("untrusted"))
}

@MainActor @Test func a4524_unknownOrAmbiguousResultsCannotImplyAMatch() throws {
    let entries = AgentSamples.agents
    let first = DashboardCheckMac(id: "a", name: "Mac", agents: entries, statuses: AgentSamples.statuses)
    let second = DashboardCheckMac(id: "b", name: "/invalid", agents: entries, statuses: AgentSamples.statuses)
    #expect(DashboardCheckRow.setupSummary(from: first, to: second) == "The last checks match on 2 · Mac and 1 · Mac.")
    #expect(DashboardCheckRow.setupSummary(from: first, to: first) == nil)
    var reports = AgentSamples.statuses
    reports["codex"]?.login = .unknown
    reports["codex"]?.loginHint = "Private detail"
    reports["opencode"] = nil
    let ambiguous = DashboardCheckMac(id: "c", name: "MAC", agents: entries + [entries[0]], statuses: reports)
    let text = try #require(DashboardCheckRow.setupSummary(from: first, to: ambiguous))
    #expect(text == "Last checks on 2 · MAC compared with 1 · Mac\nIncomplete checks · Claude Code, Codex, OpenCode")
    let none = DashboardCheckMac(id: "d", name: "D", agents: [])
    let other = DashboardCheckMac(id: "e", name: "E", agents: [])
    #expect(DashboardCheckRow.setupSummary(from: none, to: other) == nil)
}
