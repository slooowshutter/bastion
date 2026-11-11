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
    let form = OrganizationForm(organization: organization)
    let others = [organization, makeOrganization("o2", "Personal", login: "l1"), makeOrganization("o3", "Side", login: "l1"), makeOrganization("o4", "Alone", login: "l2")]
    #expect(form.sharedLoginNote(all: others) == "Shared with Personal, Side. Commits use the identity of the organization that was saved last.")
    #expect(form.sharedLoginNote(all: [organization, others[3]]) == "")
    var none = form
    none.organization.gitLoginID = ""
    #expect(none.sharedLoginNote(all: others) == "", "no login is shared with nobody")
}

@MainActor @Test func a15_theSheetShowsTheOrganizationAndSendsActions() throws {
    let form = OrganizationForm(organization: organization)
    let logins = [makeLogin("l1", "personal", account: "ana-lima"), makeLogin("l2", "work")]
    let sheet = OrganizationSettingsSheet(form: form, logins: logins, all: [organization, makeOrganization("o2", "Personal", login: "l1")])
    _ = host(sheet, size: OrganizationSettingsSheet.size)
    var actions: [OrganizationSettingsAction] = []
    sheet.onAction = { actions.append($0) }
    #expect(text(sheet, OrganizationSettingsID.name) == "Work" && text(sheet, OrganizationSettingsID.gitEmail) == "ana@example.com")
    #expect(text(sheet, OrganizationSettingsID.loginNote)?.hasPrefix("Shared with Personal.") == true)
    let menu = try #require(find(sheet, OrganizationSettingsID.login) as? NSPopUpButton)
    #expect(menu.itemTitles == ["No login", "personal (ana-lima)", "work (not logged in)"] && menu.titleOfSelectedItem == "personal (ana-lima)")
    #expect(labels(sheet).contains("Claude a") && labels(sheet).contains("Codex"))

    // The second account goes up.
    #expect(press(sheet, OrganizationSettingsID.accountUp("a2")))
    var moved = form
    moved.moveAccount(from: 1, to: 0)
    #expect(actions == [.change(moved)])
    #expect(!press(sheet, OrganizationSettingsID.accountUp("a1")), "the first one cannot go up")
    #expect(!press(sheet, OrganizationSettingsID.accountDown("a3")), "the last one cannot go down")
    #expect(sheet.form == form, "the sheet never changes its own form")

    actions = []
    #expect(press(sheet, OrganizationSettingsID.checkLogin))
    #expect(type(sheet, OrganizationSettingsID.newLoginName, "client-x") && press(sheet, OrganizationSettingsID.newLogin))
    #expect(press(sheet, OrganizationSettingsID.save) && press(sheet, OrganizationSettingsID.cancel))
    #expect(actions == [.checkLogin(gitLoginID: "l1"), .newLogin(name: "client-x"), .save(try form.update().get()), .cancel])

    var broken = form
    broken.organization.name = ""
    sheet.form = broken
    sheet.layoutSubtreeIfNeeded()
    #expect(text(sheet, OrganizationSettingsID.problem)?.isEmpty == false && !press(sheet, OrganizationSettingsID.save))
    let png = try Snapshotter.png(of: sheet, size: OrganizationSettingsSheet.size)
    try png.write(to: shotsDir.appendingPathComponent("a15-organization.png"))
    #expect(inkShare(of: png, background: Theme.Color.surface) > 0.005)
}
