import BastionKit
import Testing
@testable import BastionMacUI

@MainActor private final class A4307Setup {
    var machine = GetStartedFacts.Machine(id: "home", name: "Home", isLocal: true, isReady: true)
    var work = WorkState()
    let tab = GetStartedController(defaults: nil)
    var updates: [BNOrganization] = []
    var terminals: [String] = []
    let made: BNGitLogin

    static func organization(_ id: String) -> BNOrganization {
        var row = BNOrganization()
        row.organizationID = id
        row.name = id
        row.createdMs = 1
        return row
    }

    init() {
        var login = BNGitLogin()
        login.name = "GitHub"
        login.gitLoginID = "new"
        login.state = .loggedOut
        login.terminalID = "terminal"
        made = login
        work.organizations = [Self.organization("first"), Self.organization("second")]
        var source = GetStartedSource()
        source.machines = { [unowned self] in [self.machine] }
        source.loaded = { true }
        source.work = { [unowned self] id in id == self.machine.id ? self.work : nil }
        source.checkAgent = { _, _, _ in BNAgentStatus() }
        source.run = { [unowned self] host, command in
            #expect(host == self.machine.id)
            switch command {
            case .createGitLogin: return .success(.gitLogin(self.made))
            case .updateOrganization(let update):
                self.updates.append(update.organization)
                return .success(.organization(update.organization))
            case .checkGitLogin: return .success(.gitLogin(self.made))
            default:
                Issue.record("Unexpected setup command")
                return .success(.done(BNDone()))
            }
        }
        source.showTerminal = { [unowned self] in self.terminals.append($0) }
        tab.opensAtFirstStart = false
        tab.source = source
    }

    func begin(duringCreate: () -> Void = {}) async throws {
        tab.send(.logIn(.gh))
        duringCreate()
        try await a35Until("the test host created its login") { self.terminals == [self.made.terminalID] }
        work.gitLogins = [made]
        tab.refresh()
    }

    func finish() {
        var ready = made
        ready.state = .loggedIn
        ready.account = "octo"
        ready.terminalID = ""
        work.gitLogins = [ready]
        tab.refresh()
    }

    func expectNoUpdate() async {
        // Queue the observation after any assignment scheduled by the preceding refresh.
        let sent = await Task { @MainActor in self.updates }.value
        #expect(sent.isEmpty)
    }
}

@MainActor @Test func a4307_reorderingKeepsTheOriginalOrganizationAndTheLatestEdits() async throws {
    let setup = A4307Setup()
    try await setup.begin()
    setup.work.organizations.reverse()
    setup.finish()
    setup.tab.refresh()
    setup.work.organizations[1].name = "Edited while signing in"
    var expected = setup.work.organizations[1]
    expected.gitLoginID = setup.made.gitLoginID
    try await a35Until("the original organization received the login") { !setup.updates.isEmpty }
    #expect(setup.updates == [expected])
}

@MainActor @Test func a4307_noOrganizationAtStartStillOpensTheTerminalWithoutAssigningLater() async throws {
    let setup = A4307Setup()
    setup.work.organizations = []
    try await setup.begin { setup.work.organizations = [A4307Setup.organization("later")] }
    setup.finish()
    await setup.expectNoUpdate()
}

@MainActor @Test func a4307_losingTheOriginalRecipientRetiresTheAssignment() async throws {
    let changes: [@MainActor (A4307Setup) -> Void] = [
        { setup in setup.work.organizations[0].createdMs += 1 },
        { setup in setup.work.organizations.removeFirst() },
        { setup in setup.work.organizations.append(A4307Setup.organization("first")) },
        { setup in setup.work.organizations[0].gitLoginID = "different" },
        { setup in setup.machine.isReady = false },
        { setup in setup.work.gitLogins = [] },
        { setup in setup.work.gitLogins.append(setup.made) },
        { setup in setup.work.gitLogins[0].terminalID = "other" },
    ]
    for change in changes {
        let setup = A4307Setup()
        try await setup.begin()
        let saved = setup.work
        change(setup)
        setup.tab.refresh()
        setup.work = saved
        setup.machine.isReady = true
        setup.finish()
        await setup.expectNoUpdate()
    }
}

@MainActor @Test func a4307_recheckBothRowsBeforeTheUpdateRuns() async throws {
    let changes: [@MainActor (A4307Setup) -> Void] = [
        { setup in setup.work.organizations[0].gitLoginID = "another" },
        { setup in setup.work.gitLogins[0].account = "another" },
        { setup in setup.work.gitLogins[0].state = .loggedOut },
        { setup in setup.work.gitLogins = [] },
    ]
    for change in changes {
        let setup = A4307Setup()
        try await setup.begin()
        setup.finish()
        change(setup)
        await setup.expectNoUpdate()
    }
}

@MainActor @Test func a4307_verifiedLoginWorksEvenWhenGitHubOmitsTheAccountName() async throws {
    // The host can see a successful gh exit without an account line (E25).
    let setup = A4307Setup()
    try await setup.begin()
    setup.work.gitLogins[0].state = .loggedIn
    setup.work.gitLogins[0].terminalID = ""
    setup.work.gitLogins[0].account = ""
    setup.tab.refresh()
    try await a35Until("the original organization received the login") { !setup.updates.isEmpty }
    var expected = setup.work.organizations[0]
    expected.gitLoginID = setup.made.gitLoginID
    #expect(setup.updates == [expected])
}
