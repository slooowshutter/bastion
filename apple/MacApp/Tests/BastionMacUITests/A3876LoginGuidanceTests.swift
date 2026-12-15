import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@Test func a3876_theTwoManualLoginToolsDoNotPromiseAPrefilledCommand() {
    for tool in GetStartedToolID.allCases {
        for state in [GetStartedToolState.signedOut, .inTerminal] {
            let text = GetStartedText.detail(tool, state, mac: "Office")
            #expect(text?.contains("Office") == true && text?.contains(tool.login) == true)
            #expect(text?.contains("Type ") == (tool != .codex))
        }
    }
}

@MainActor private final class A3876Hosts {
    var mac = GetStartedFacts.Machine(id: "home", name: "Home", isLocal: true, isReady: true)
    var work = WorkState()
    var opened: [String] = []
    var terminals = Set<String>()
    var state = BNAgentStatus()

    init() {
        var account = BNAgentAccount()
        account.accountID = "second"
        account.agent = "claude"
        account.name = "b"
        var org = BNOrganization()
        org.organizationID = "team"
        org.accounts = [account]
        work.organizations = [org]
        state.agentID = "claude"
        state.found = true
        state.login = .unknown
    }

    var source: GetStartedSource {
        var source = GetStartedSource()
        source.machines = { [self] in [mac] }
        source.work = { [self] _ in work }
        source.loaded = { true }
        source.checkAgent = { [self] _, id, _ in id == "claude" ? state : BNAgentStatus() }
        source.agentTerminals = { [self] in terminals }
        source.logIn = { [self] machine, tool, account in
            opened.append("\(machine)/\(tool)/\(account)")
            terminals.insert("login")
            return nil
        }
        return source
    }
}

@MainActor @Test func a3876_foundClaudeOffersOneOptionalLoginForTheCheckedAccount() async throws {
    let source = A3876Hosts()
    let controller = GetStartedController(defaults: nil)
    controller.source = source.source
    controller.send(.next)
    controller.send(.next)
    #expect(controller.model.progress.current == .tools)
    try await a35Until("Claude was found") { controller.model.facts.claudeLogin != nil }
    #expect(controller.model.facts.tools[.claude]?.isReady == true)
    let id = GetStartedID.logIn(.claude)
    let button = try #require(find(controller.view, id) as? GSButton)
    #expect(source.opened.isEmpty)
    button.onPress?()
    button.onPress?()
    try await a35Until("The optional login opened") { !source.opened.isEmpty }
    #expect(source.opened == ["home/claude/b"])
    controller.refresh()
    #expect(controller.model.facts.tools[.claude] == .inTerminal)
    source.state.login = .loggedIn
    source.terminals.removeAll()
    controller.refresh()
    try await a35Until("The check completed after login") { controller.model.facts.tools[.claude]?.isReady == true }
    #expect(controller.model.facts.claudeLogin == nil)
    #expect(find(controller.view, id) == nil)
}

@MainActor @Test func a3876_staleLoginControlsCannotChooseADifferentMachineOrAccount() async throws {
    let source = A3876Hosts()
    let controller = GetStartedController(defaults: nil)
    controller.source = source.source
    controller.send(.next)
    controller.send(.next)
    #expect(controller.model.progress.current == .tools)
    try await a35Until("Found the installed tool") { controller.model.facts.claudeLogin != nil }
    let id = GetStartedID.logIn(.claude)
    let old = try #require(find(controller.view, id) as? GSButton)
    source.mac.isReady = false
    old.onPress?()
    #expect(controller.model.facts.tools[.claude]?.isReady == true)
    source.mac.isReady = true
    source.work.organizations = []
    old.onPress?()
    #expect(controller.model.facts.tools[.claude]?.isReady == true)
    controller.refresh()
    old.onPress?()
    #expect(controller.model.facts.claudeLogin == nil && source.opened.isEmpty)
}
