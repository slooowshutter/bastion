import AppKit
import PitwallKit
import Testing

@testable import PitwallMacUI

// Extra tests of card A15: the parts of the sheet the acceptance tests do not
// reach: the "No login" choice, the state of the "Add" and "Check" buttons,
// and the list that becomes empty.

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
    o.accounts = [account("a1", "claude", "Claude a"), account("a2", "codex", "Codex")]
    return o
}

@MainActor @Test func a15_noLoginSendsAnEmptyGitLoginID() {
    let form = OrganizationForm(organization: organization)
    let sheet = OrganizationSettingsSheet(form: form, logins: [makeLogin("l1", "personal", account: "ana-lima")])
    _ = host(sheet, size: OrganizationSettingsSheet.size)
    var actions: [OrganizationSettingsAction] = []
    sheet.onAction = { actions.append($0) }

    let menu = find(sheet, OrganizationSettingsID.login) as? NSPopUpButton
    #expect(menu != nil)
    menu?.selectItem(at: 0)
    if let action = menu?.action { NSApp.sendAction(action, to: menu?.target, from: menu) }

    var expected = form
    expected.organization.gitLoginID = ""
    #expect(actions == [.change(expected)])
    #expect(sheet.form == form, "the sheet never changes its own form")
}

@MainActor @Test func a15_addIsOffWithAnEmptyName() {
    let form = OrganizationForm(organization: organization)
    let sheet = OrganizationSettingsSheet(form: form, logins: [])
    _ = host(sheet, size: OrganizationSettingsSheet.size)
    var actions: [OrganizationSettingsAction] = []
    sheet.onAction = { actions.append($0) }

    #expect(!press(sheet, OrganizationSettingsID.addAccount), "Add is off while the name is empty")
    #expect(type(sheet, OrganizationSettingsID.newAccountName, "  Claude c  "))
    #expect(press(sheet, OrganizationSettingsID.addAccount))

    #expect(actions.count == 1)
    guard case .change(let changed)? = actions.first else {
        Issue.record("expected a change")
        return
    }
    #expect(changed.organization.accounts.count == 3)
    #expect(changed.organization.accounts.last?.name == "Claude c")
    #expect(changed.organization.accounts.last?.agent == "claude")
}

@MainActor @Test func a15_removingTheOnlyAccountLeavesAnEmptyList() {
    var organization = makeOrganization("o1", "Work", login: "l1")
    organization.accounts = [account("a1", "claude", "Claude a")]
    let form = OrganizationForm(organization: organization)
    let sheet = OrganizationSettingsSheet(form: form, logins: [])
    _ = host(sheet, size: OrganizationSettingsSheet.size)
    var actions: [OrganizationSettingsAction] = []
    sheet.onAction = { actions.append($0) }

    #expect(press(sheet, OrganizationSettingsID.accountRemove("a1")))
    var expected = form
    expected.removeAccount(id: "a1")
    #expect(actions == [.change(expected)])

    // The owner sets the new model: the list is empty and the sheet lays out.
    sheet.form = expected
    sheet.layoutSubtreeIfNeeded()
    #expect(sheet.form.organization.accounts.isEmpty)
    #expect(find(sheet, OrganizationSettingsID.account("a1")) == nil)
}

@MainActor @Test func a15_checkIsOffWithoutALogin() {
    var organization = makeOrganization("o1", "Work")
    organization.accounts = []
    let form = OrganizationForm(organization: organization)
    let sheet = OrganizationSettingsSheet(form: form, logins: [])
    _ = host(sheet, size: OrganizationSettingsSheet.size)

    #expect(!press(sheet, OrganizationSettingsID.checkLogin), "Check is off when the organization has no login")
}
