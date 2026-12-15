import Foundation

/// Labels of the assigned accounts on one Mac. Assignment says nothing
/// about sign-in state or what the account can access.
public enum OrganizationAccounts {
    public static func names(_ owner: BNOrganization, in work: WorkState) -> [String] {
        guard !owner.organizationID.isEmpty,
              work.organizations.filter({ $0.organizationID == owner.organizationID }) == [owner] else { return [] }
        var result = uniqueAccounts(owner, in: work.organizations).compactMap { account -> String? in
            guard let agent = AgentKinds.of(id: account.agent), let name = display(account.name) else { return nil }
            return "\(agent.name) · \(name)"
        }
        if !owner.gitLoginID.isEmpty {
            let logins = GitLoginAssignments(work) { display($0) ?? "" }.rows
            if let login = logins.first(where: { $0.id == owner.gitLoginID }), !login.name.isEmpty,
               logins.filter({ $0.name.lowercased() == login.name.lowercased() }).count == 1 {
                result.append("GitHub · \(login.name)")
            }
        }
        return result
    }

    /// Limit samples carry a kind and a name, without their organization.
    /// A preference can only be offered when that identifies a single owner.
    public static func claudeOwner(of name: String, in organizations: [BNOrganization]) -> BNOrganization? {
        let claude = AgentKinds.claude.id
        guard let owner = organizations.first(where: { org in
            org.accounts.contains { $0.agent == claude && $0.name.utf8.elementsEqual(name.utf8) }
        }), verified(owner, in: organizations) else { return nil }
        return owner
    }

    static func verified(_ owner: BNOrganization, in organizations: [BNOrganization]) -> Bool {
        guard BastionID.isValid(owner.organizationID), display(owner.name) == owner.name,
              organizations.filter({ $0.organizationID == owner.organizationID }) == [owner],
              organizations.count(where: { display($0.name)?.lowercased() == owner.name.lowercased() }) == 1,
              uniqueAccounts(owner, in: organizations).count == owner.accounts.count else { return false }
        return owner.accounts.allSatisfy { account in
            BastionID.isValid(account.accountID) && AgentKinds.ids.contains(account.agent)
                && (account.agent != AgentKinds.claude.id || display(account.name) == account.name)
        }
    }

    private static func uniqueAccounts(_ owner: BNOrganization, in organizations: [BNOrganization]) -> [BNAgentAccount] {
        let accounts = organizations.flatMap(\.accounts)
        let ids = Dictionary(grouping: accounts, by: \.accountID)
        let labels = Dictionary(grouping: accounts, by: label)
        return owner.accounts.filter {
            !$0.accountID.isEmpty && ids[$0.accountID]?.count == 1 && labels[label($0)]?.count == 1
        }
    }

    private static func label(_ account: BNAgentAccount) -> String {
        account.agent + "\0" + account.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    public static func display(_ raw: String) -> String? {
        let name = raw.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, name.unicodeScalars.count <= Limits.nameMaxChars, raw.rangeOfCharacter(from: .controlCharacters) == nil,
              name.wholeMatch(of: /[\p{L}\p{M}\p{N} ._@+()'’&-]+/) != nil,
              name.lowercased().firstMatch(of: /(^| )(gh[pousr]_|github_pat_|sk-|xox[a-z]-|bearer )/) == nil
        else { return nil }
        return name
    }
}
