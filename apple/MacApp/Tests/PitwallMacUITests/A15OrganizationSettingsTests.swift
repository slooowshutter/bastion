import AppKit
import PitwallKit
import Testing

@testable import PitwallMacUI

// Acceptance tests of card A15: the settings of an organization.

private func account(_ id: String, _ agent: String, _ name: String) -> PWAgentAccount {
    var a = PWAgentAccount()
    a.accountID = id
    a.agent = agent
    a.name = name
    return a
}

private var organization: PWOrganization {
    var o = makeOrganization("o1", "Work", login: "l1")
    o.gitName = "Ana Lima"
    o.gitEmail = "ana@example.com"
    o.accounts = [account("a1", "claude", "Claude a"), account("a2", "claude", "Claude b"), account("a3", "codex", "Codex")]
    return o
}

@Test func a15_theAccountsMoveAndTheCommandIsTrimmed() throws {
    var form = OrganizationForm(organization: organization)
    form.moveAccount(from: 2, to: 0)
    #expect(form.organization.accounts.map(\.accountID) == ["a3", "a1", "a2"])
    form.moveAccount(from: 0, to: 2)
    #expect(form.organization.accounts.map(\.accountID) == ["a1", "a2", "a3"])
    form.moveAccount(from: 5, to: 0)
    form.moveAccount(from: 0, to: 3)
    form.moveAccount(from: -1, to: 0)
    #expect(form.organization.accounts.map(\.accountID) == ["a1", "a2", "a3"], "places outside the list change nothing")
    form.removeAccount(id: "a2")
    form.removeAccount(id: "nobody")
    form.addAccount(agent: "acp", name: "OpenCode")
    #expect(form.organization.accounts.map(\.name) == ["Claude a", "Codex", "OpenCode"])
    let added = form.organization.accounts[2]
    #expect(PitwallID.isValid(added.accountID) && added.agent == "acp")

    form.organization.name = "  Work  "
    form.organization.gitName = " Ana "
    let update = try form.update().get()
    #expect(update.organization.name == "Work" && update.organization.gitName == "Ana" && update.organization.organizationID == "o1")
    #expect(update.organization.accounts == form.organization.accounts && update.organization.gitLoginID == "l1")
}

@Test func a15_theFirstProblemIsNamed() {
    func problem(_ change: (inout OrganizationForm) -> Void) -> OrganizationForm.Problem? {
        var form = OrganizationForm(organization: organization)
        change(&form)
        if case .failure(let problem) = form.update() { return problem }
        return nil
    }
    #expect(problem { _ in } == nil)
    #expect(problem { $0.organization.name = " " } == .name)
    #expect(problem { $0.organization.name = "a/b" } == .name)
    #expect(problem { $0.organization.gitEmail = "a\nb" } == .gitIdentity)
    #expect(problem { $0.organization.accounts[1].name = "" } == .account(index: 1))
    #expect(problem { $0.organization.accounts[2].agent = "gpt" } == .account(index: 2))
    #expect(problem { $0.organization.name = ""; $0.organization.accounts[0].name = "" } == .name)
    #expect(problem { $0.organization.gitName = ""; $0.organization.gitEmail = "" } == nil, "no identity is fine: the one of the host user counts")
}

@Test func a15_theWordsForALogin() {
    #expect(OrganizationForm.loginText(makeLogin("l1", "personal", account: "ana-lima")) == "personal (ana-lima)")
    #expect(OrganizationForm.loginText(makeLogin("l2", "work")) == "work (not logged in)")
}

/// Card A949: the sheet is the Settings window's Account page. Each row sends what the sheet sent, when its edit
/// ends: a move of an account at once, "Check" and "New login" with their button; a name that the form refuses
/// shows its problem on its row and sends nothing.
@MainActor @Test func a15_thePageShowsTheOrganizationAndSendsActions() async throws {
    let rig = A949Rig(organizations: [organization])
    let host = try await rig.connect()
    let window = try A949Window(source: rig.source)
    defer { window.finish() }
    let root = try window.root
    let ref = OrganizationRef(hostID: "home", organizationID: "o1")
    let form = OrganizationForm(organization: organization)
    #expect(text(root, OrganizationSettingsID.name) == "Work" && text(root, OrganizationSettingsID.gitEmail) == "ana@example.com")
    #expect(try a949Titles(root, OrganizationSettingsID.login) == ["No login", "personal\tana-lima", "work\tNot logged in"])
    #expect(try a949Ticked(root, OrganizationSettingsID.login) == "personal\tana-lima")
    #expect(rig.content.accounts.map(\.name) == ["Claude a", "Claude b", "Codex"])
    #expect(find(root, OrganizationSettingsID.account("a1")) != nil && find(root, OrganizationSettingsID.account("a3")) != nil)

    // The second account goes up: the form with it moved, saved at once.
    #expect(press(root, OrganizationSettingsID.accountUp("a2")))
    var moved = form
    moved.moveAccount(from: 1, to: 0)
    #expect(rig.actions == [.change(moved, row: OrganizationSettingsID.accounts, of: ref)])
    try await waitUntil("update_organization", seconds: 30) { await A949Rig.updates(host).count == 1 }
    let movedUpdate = try moved.update().get()
    #expect(await A949Rig.updates(host).first == movedUpdate)
    // Until the host's update, the page shows the order it sent.
    window.layout()
    #expect(rig.content.accounts.map(\.id) == ["a2", "a1", "a3"])
    #expect(!press(root, OrganizationSettingsID.accountUp("a2")), "the first one cannot go up")
    #expect(!press(root, OrganizationSettingsID.accountDown("a3")), "the last one cannot go down")

    rig.actions = []
    #expect(press(root, OrganizationSettingsID.checkLogin))
    #expect(type(root, OrganizationSettingsID.newLoginName, "client-x"))
    window.layout()
    #expect(press(root, OrganizationSettingsID.newLogin))
    #expect(rig.actions == [.checkLogin(gitLoginID: "l1", of: ref), .newLogin(name: "client-x", of: ref)])

    // A name that the form refuses: its problem on its row, nothing sent.
    rig.actions = []
    try a949Enter(window, OrganizationSettingsID.name, "a/b")
    window.layout()
    #expect(rig.work.organizationNotes(of: ref)[OrganizationSettingsID.name] == OrganizationForm.Problem.name.message)
    #expect(rig.content.note(OrganizationSettingsID.name) == OrganizationForm.Problem.name.message)
    try await rig.drain()
    #expect(await A949Rig.updates(host).count == 1)
    try window.shot("a15-organization-graphite.png")
    await rig.stop()
}
