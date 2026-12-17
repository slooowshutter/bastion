import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor private final class A4424Setup {
    let controller = GetStartedController(defaults: nil)
    var work = WorkState()
    var checks = [String]()
    var logins = [String]()
    var terminals = [String]()
    var refreshes = 0

    init(dock: DockAppHost? = nil) {
        work.organizations = [.with {
            $0.organizationID = "team"
            $0.accounts = ["claude", "codex"].map { agent in
                BNAgentAccount.with { $0.agent = agent; $0.name = "b"; $0.accountID = agent }
            }
        }]
        var source = GetStartedSource()
        source.machines = { [.init(id: "home", name: "Home", isLocal: true, isReady: true)] }
        source.work = { [weak self] _ in self?.work }
        source.loaded = { [weak self] in self?.refreshes += 1; return true }
        source.checkAgent = { [weak self] _, agent, account in
            self?.checks.append(agent)
            return .with { $0.agentID = agent; $0.account = account; $0.found = true; $0.login = .loggedOut }
        }
        source.logIn = { [weak self] host, agent, account in
            self?.logins.append("\(host)/\(agent)/\(account)")
            return nil
        }
        source.run = { [weak self] host, command in
            guard case .createGitLogin(let create) = command else {
                Issue.record("Unexpected command")
                return .failure(.init(code: .unspecified, message: "Unexpected command"))
            }
            self?.logins.append("\(host)/gh/\(create.name)")
            return .success(.gitLogin(.with { $0.gitLoginID = "new"; $0.name = create.name; $0.terminalID = "terminal" }))
        }
        source.showTerminal = { [weak self] id in self?.terminals.append(id) }
        controller.dock = dock
        controller.source = source
        controller.send(.next)
        controller.send(.next)
    }

    func button(_ tool: GetStartedToolID) async throws -> GSButton {
        try await a35Until("All three tools signed out") {
            GetStartedToolID.allCases.allSatisfy { self.controller.model.facts.tools[$0] == .signedOut }
        }
        return try #require(find(controller.view, GetStartedID.logIn(tool)) as? GSButton)
    }
}

@MainActor @Test(arguments: GetStartedToolID.allCases)
func a4424_onlyTheCurrentEnabledRowCanOpenOneLogin(_ tool: GetStartedToolID) async throws {
    let setup = A4424Setup()
    let old = try await setup.button(tool)
    let controller = setup.controller
    controller.send(.back)
    controller.send(.next)
    old.onPress?()
    let button = try await setup.button(tool)
    #expect(button !== old)
    button.isHidden = true
    button.onPress?()
    button.isHidden = false
    button.isEnabled = false
    button.onPress?()
    button.isEnabled = true
    controller.refresh()
    #expect(controller.model.facts.tools[tool] == .signedOut && setup.logins.isEmpty)
    button.onPress?()
    controller.refresh()
    button.onPress?()
    try await a35Until("One login started") { !setup.logins.isEmpty }
    #expect(setup.logins == [tool == .gh ? "home/gh/GitHub" : "home/\(tool.rawValue)/b"])
    #expect(setup.terminals == (tool == .gh ? ["terminal"] : []))
    #expect(controller.model.facts.tools[tool] == .inTerminal)
    #expect(setup.checks.sorted() == ["claude", "codex"])
}

@MainActor @Test(arguments: GetStartedToolID.allCases)
func a4424_queuedClickCannotOutliveTheSetupVisit(_ tool: GetStartedToolID) async throws {
    let setup = A4424Setup()
    let old = try await setup.button(tool)
    old.onPress?()
    setup.controller.send(.back)
    setup.controller.send(.next)
    let before = setup.refreshes
    try await a35Until("The queued click was processed") { setup.refreshes > before }
    let fresh = try await setup.button(tool)
    #expect(fresh !== old && setup.logins.isEmpty && setup.terminals.isEmpty)
    #expect(setup.checks.sorted() == ["claude", "codex"])
}

@MainActor @Test(arguments: GetStartedToolID.allCases)
func a4424_accountReplacementBetweenClickAndDispatchCannotRetargetLogin(_ tool: GetStartedToolID) async throws {
    let setup = A4424Setup()
    let button = try await setup.button(tool)
    button.onPress?()
    if tool == .gh {
        setup.work.organizations[0].gitLoginID = "replacement"
    } else {
        let index = try #require(setup.work.organizations[0].accounts.firstIndex { $0.agent == tool.rawValue })
        setup.work.organizations[0].accounts[index].accountID = "replacement"
    }
    try await a35Until("A fresh row replaced the stale offer") {
        let target = setup.controller.model.facts.signedOutLogins[tool]
        return tool == .gh ? target?.accountID == "replacement" : target == nil
    }
    #expect(setup.logins.isEmpty && setup.terminals.isEmpty)
    #expect(setup.checks.sorted() == ["claude", "codex"])
    if tool.isAgent {
        let retry = try #require(find(setup.controller.view, GetStartedID.checkAgain + "." + tool.rawValue) as? GSButton)
        retry.onPress?()
        _ = try await setup.button(tool)
        #expect(setup.logins.isEmpty)
    }
}

@MainActor @Test func a4424_anExternalGitHubSignInCancelsTheQueuedLogin() async throws {
    let setup = A4424Setup()
    let button = try await setup.button(.gh)
    button.onPress?()
    setup.work.gitLogins = [.with { $0.gitLoginID = "other"; $0.state = .loggedIn }]
    try await a35Until("GitHub is already connected") { setup.controller.model.facts.tools[.gh]?.isReady == true }
    #expect(setup.logins.isEmpty && setup.terminals.isEmpty)
}

@MainActor @Test func a4424_paletteAndWrongWindowBlockLogin() async throws {
    let dock = dockHost()
    let setup = A4424Setup(dock: dock)
    let button = try await setup.button(.codex)
    dock.controller.openPalette(animated: false)
    #expect(dock.controller.palette.isOpen)
    button.onPress?()
    setup.controller.refresh()
    #expect(setup.controller.model.facts.tools[.codex] == .signedOut)
    dock.controller.palette.close()
    let other = NSWindow(contentRect: setup.controller.view.bounds, styleMask: [], backing: .buffered, defer: true)
    other.contentView = setup.controller.view
    let moved = try await setup.button(.codex)
    #expect(moved !== button)
    moved.onPress?()
    setup.controller.refresh()
    #expect(setup.controller.model.facts.tools[.codex] == .signedOut && setup.logins.isEmpty)
}

@MainActor @Test func a4424_disconnectedHostLosesAllLoginOffers() async throws {
    let writes = Shared(0)
    try await withFixApp(answer: { command in
        switch command.body {
        case .checkAgent(let check):
            return .agentStatus(.with { $0.agentID = check.agentID; $0.found = true; $0.login = .loggedOut })
        case .openAgentLogin, .createGitLogin:
            writes.change { $0 += 1 }
            return nil
        default: return nil
        }
    }) { app, dock in
        let setup = app.getStarted
        // Chat can connect before the host snapshot enables Continue on the machine step.
        try await a35Until("Setup received the Mac’s first snapshot") {
            setup.model.facts.machine("rec-box")?.isReady == true
        }
        setup.send(.choose(machineID: "rec-box"))
        setup.send(.next)
        setup.send(.next)
        try #require(setup.model.progress.current == .tools)
        dock.openGetStarted(setup.panel, alone: true)
        try await a35Until("The connected Mac offered all tools") {
            setup.model.facts.signedOutLogins.count == GetStartedToolID.allCases.count
        }
        let old = try GetStartedToolID.allCases.map { tool in
            try #require(find(setup.view, GetStartedID.logIn(tool)) as? GSButton)
        }
        let host = try #require(app.hosts["rec-box"])
        defer { app.hosts["rec-box"] = host }
        app.hosts["rec-box"]?.connectionState = .disconnected
        for button in old { button.onPress?() }
        setup.refresh()
        #expect(setup.model.facts.signedOutLogins.isEmpty)
        #expect(!setup.model.facts.tools.values.contains(.inTerminal))
        app.hosts["rec-box"] = host
        setup.refresh()
        for button in old { button.onPress?() }
        setup.refresh()
        #expect(setup.model.facts.signedOutLogins.count == old.count && writes.value == 0)
    }
}
