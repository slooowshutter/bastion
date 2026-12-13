import BastionKit
import Testing

private func a3559Account(_ id: String, _ agent: String, _ name: String) -> BNAgentAccount {
    .with { $0.accountID = id; $0.agent = agent; $0.name = name }
}

@Test func a3559_onlyTheSelectedOrganizationsNamedAssignmentsOnThisMac() {
    var work = WorkState()
    var org = BNOrganization()
    org.organizationID = "org"
    org.accounts = [a3559Account("first", "claude", "  Équipe  "), a3559Account("second", "codex", "Review")]
    org.gitLoginID = "github"
    work.gitLogins = [.with { $0.gitLoginID = "github"; $0.name = "Personal" }]
    #expect(OrganizationAccounts.names(org, in: work).isEmpty)
    work.organizations = [org]
    #expect(OrganizationAccounts.names(org, in: work) == ["Claude Code · Équipe", "Codex · Review", "GitHub · Personal"])
    var stale = org
    stale.accounts = []
    #expect(OrganizationAccounts.names(stale, in: work).isEmpty)
    work.organizations.append(stale)
    #expect(OrganizationAccounts.names(org, in: work).isEmpty)
    stale.organizationID = "other"
    stale.accounts = [a3559Account("first", "codex", "Other"), a3559Account("third", "codex", "review")]
    work.organizations = [org, stale]
    work.gitLogins.append(.with { $0.gitLoginID = "github"; $0.name = "Other" })
    #expect(OrganizationAccounts.names(org, in: work).isEmpty)
}

@Test func a3559_pathsPrivateValuesAndUnsupportedAccountKindsStayHidden() {
    var work = WorkState()
    var org = BNOrganization()
    org.organizationID = "org"
    org.gitLoginID = "github"
    org.accounts = [
        a3559Account("", "codex", "No identity"), a3559Account("1", "", "Unknown"),
        a3559Account("2", "new", "Unsupported"), a3559Account("3", "claude", " "),
        a3559Account("4", "codex", "https://example.invalid/me"), a3559Account("5", "codex", "~/profile"),
        a3559Account("6", "acp", "one\ntwo"), a3559Account("7", "codex", "Bearer redacted"),
        a3559Account("8", "codex", "Name=Value"), a3559Account("9", "codex", "user:info"),
    ]
    work.organizations = [org]
    work.gitLogins = [.with { $0.gitLoginID = "github"; $0.name = "/Users/example/gh" }]
    #expect(OrganizationAccounts.names(org, in: work).isEmpty)
}
