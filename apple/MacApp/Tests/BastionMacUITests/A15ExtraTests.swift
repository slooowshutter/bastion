import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

// Extra tests of card A15: the parts of the sheet the acceptance tests do not
// reach: the "No login" choice, the state of the "Add" and "Check" buttons,
// and the list that becomes empty. Card A949: on the Account page, which took
// the sheet's place; each change is saved at once, as the page does.

private func account(_ id: String, _ agent: String, _ name: String) -> BNAgentAccount {
    var a = BNAgentAccount()
    a.accountID = id
    a.agent = agent
    a.name = name
    return a
}

private var organization: BNOrganization {
    var o = makeOrganization("o1", "Work", login: "l1")
    o.gitName = "Ana Lima"
    o.gitEmail = "ana@example.com"
    o.accounts = [account("a1", "claude", "Claude a"), account("a2", "codex", "Codex")]
    return o
}

@MainActor @Test func a15_noLoginSendsAnEmptyGitLoginID() async throws {
    var organization = organization
    organization.gitLoginID = "l1"
    let rig = A949Rig(organizations: [organization])
    let host = try await rig.connect()
    let window = try A949Window(source: rig.source)
    defer { window.finish() }
    let ref = OrganizationRef(hostID: "home", organizationID: "o1")

    #expect(try a949Choose(window.root, OrganizationSettingsID.login, "No login"))
    var expected = OrganizationForm(organization: organization)
    expected.organization.gitLoginID = ""
    #expect(rig.actions == [.change(expected, row: OrganizationSettingsID.login, of: ref)])
    try await waitUntil("update_organization", seconds: 30) { await A949Rig.updates(host).count == 1 }
    #expect(await A949Rig.updates(host).first?.organization.gitLoginID == "")
    await rig.stop()
}

@MainActor @Test func a15_addIsOffWithAnEmptyName() async throws {
    let rig = A949Rig(organizations: [organization])
    let host = try await rig.connect()
    let window = try A949Window(source: rig.source)
    defer { window.finish() }
    let root = try window.root

    #expect(!press(root, OrganizationSettingsID.addAccount), "Add is off while the name is empty")
    #expect(type(root, OrganizationSettingsID.newAccountName, "  Claude c  "))
    window.layout()
    #expect(press(root, OrganizationSettingsID.addAccount))

    #expect(rig.actions.count == 1)
    guard case .change(let changed, OrganizationSettingsID.addAccount, _, false)? = rig.actions.first else {
        Issue.record("expected a change of the accounts: \(rig.actions)")
        return
    }
    #expect(changed.organization.accounts.count == 3)
    #expect(changed.organization.accounts.last?.name == "Claude c")
    #expect(changed.organization.accounts.last?.agent == "claude")
    try await waitUntil("update_organization", seconds: 30) { await A949Rig.updates(host).count == 1 }
    // The field is empty again, and Add off.
    window.layout()
    #expect(text(root, OrganizationSettingsID.newAccountName) == "" && !press(root, OrganizationSettingsID.addAccount))
    await rig.stop()
}

@MainActor @Test func a15_removingTheOnlyAccountLeavesAnEmptyList() async throws {
    var organization = makeOrganization("o1", "Work", login: "l1")
    organization.accounts = [account("a1", "claude", "Claude a")]
    let rig = A949Rig(organizations: [organization])
    let host = try await rig.connect()
    let window = try A949Window(source: rig.source)
    defer { window.finish() }
    let ref = OrganizationRef(hostID: "home", organizationID: "o1")

    // Card A949b: the page asks first, under the row.
    #expect(press(try window.root, OrganizationSettingsID.accountRemove("a1")))
    window.layout()
    #expect(rig.actions.isEmpty)
    #expect(press(try window.root, OrganizationSettingsID.accountRemoveConfirm("a1")))
    var expected = OrganizationForm(organization: organization)
    expected.removeAccount(id: "a1")
    #expect(rig.actions == [.change(expected, row: OrganizationSettingsID.accounts, of: ref)])

    // The host's update: the list is empty and the page lays out.
    try await waitUntil("update_organization", seconds: 30) { await A949Rig.updates(host).count == 1 }
    rig.apply(try #require(await A949Rig.updates(host).first))
    window.layout()
    #expect(rig.content.accounts.isEmpty)
    #expect(find(try window.root, OrganizationSettingsID.account("a1")) == nil)
    await rig.stop()
}

@MainActor @Test func a15_checkIsOffWithoutALogin() throws {
    var organization = makeOrganization("o1", "Work")
    organization.accounts = []
    let rig = A949Rig(organizations: [organization])
    let window = try A949Window(source: rig.source)
    defer { window.finish() }

    #expect(!press(try window.root, OrganizationSettingsID.checkLogin), "Check is not there when the organization has no login")
}
