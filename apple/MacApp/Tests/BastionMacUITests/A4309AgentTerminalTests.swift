import Testing
@testable import BastionKit
@testable import BastionMacUI

@MainActor private final class A4309Source {
    var open = Set<String>()
    var checks: [String] = []
    var requests: [String] = []

    func make() -> GetStartedController {
        let tab = GetStartedController(defaults: nil)
        var source = GetStartedSource()
        source.loaded = { true }
        source.machines = {
            [.init(id: "home", name: "Home", isLocal: true, isReady: true),
             .init(id: "office", name: "Office", isLocal: false, isReady: true)]
        }
        source.work = { _ in WorkState() }
        source.checkAgent = { [self] host, agent, account in
            checks.append("\(host)/\(agent)/\(account)")
            var status = BNAgentStatus()
            status.agentID = agent
            status.found = true
            status.login = .loggedOut
            return status
        }
        source.agentTerminals = { [self] in open }
        source.logIn = { [self, weak tab] host, agent, account in
            let id = "\(host)/\(agent)/\(requests.count)"
            requests.append(id)
            open.insert(id)
            tab?.agentLogin(on: host, agentID: agent, account: account)?.terminalID = id
            return nil
        }
        tab.source = source
        return tab
    }
}

@MainActor @Test func a4309_theExactTerminalClosesOnlyItsOwnWaitAcrossToolsAndMacs() async throws {
    let source = A4309Source()
    let tab = source.make()
    try await a35Until("both checks on the first Mac") { tab.model.facts.tools[.codex] == .signedOut && tab.model.facts.tools[.claude] == .signedOut }
    tab.send(.logIn(.codex))
    tab.send(.logIn(.codex))
    tab.send(.logIn(.claude))
    try await a35Until("both terminals opened") { source.requests.count == 2 }
    tab.send(.choose(machineID: "office"))
    try await a35Until("both checks on the second Mac") { tab.model.facts.tools[.codex] == .signedOut && tab.model.facts.tools[.claude] == .signedOut }
    tab.send(.logIn(.codex))
    try await a35Until("login on the second Mac") { source.requests.count == 3 }
    source.open.insert("unrelated")
    tab.refresh()
    source.checks.removeAll()
    source.open.remove("unrelated")
    tab.refresh()
    #expect(tab.model.facts.tools[.codex] == .inTerminal)
    tab.send(.choose(machineID: "home"))
    #expect(tab.model.facts.tools[.codex] == .inTerminal)
    #expect(tab.model.facts.tools[.claude] == .inTerminal)
    let id = try #require(source.open.first { $0.hasPrefix("home/claude/") })
    source.open.remove(id)
    tab.refresh()
    try await a35Until("Claude checked again") { tab.model.facts.tools[.claude] == .signedOut }
    #expect(source.checks == ["home/claude/a"])
    #expect(tab.model.facts.tools[.codex] == .inTerminal)
    tab.send(.choose(machineID: "office"))
    #expect(tab.model.facts.tools[.codex] == .inTerminal)
    #expect(source.requests.count == 3)
}

@MainActor @Test func a4309_checkAgainRetiresTheOldAttemptBeforeStartingAnother() async throws {
    let source = A4309Source()
    let tab = source.make()
    try await a35Until("initial check") { tab.model.facts.tools[.codex] == .signedOut }
    tab.send(.logIn(.codex))
    try await a35Until("initial login") { source.requests.count == 1 }
    let old = try #require(tab.agentLogin(on: "home", agentID: "codex", account: "a"))
    #expect(tab.agentLogin(on: "home", agentID: "codex", account: "other") == nil)
    tab.send(.checkAgain)
    try await a35Until("a fresh check") { tab.model.facts.tools[.codex] == .signedOut }
    tab.send(.logIn(.codex))
    try await a35Until("new login") { source.requests.count == 2 }
    tab.refresh()
    old.terminalID = "late"
    source.open.remove(source.requests[0])
    tab.refresh()
    #expect(tab.model.facts.tools[.codex] == .inTerminal)
    source.open.remove(source.requests[1])
    tab.refresh()
    try await a35Until("the new terminal closed") { tab.model.facts.tools[.codex] == .signedOut }
}
