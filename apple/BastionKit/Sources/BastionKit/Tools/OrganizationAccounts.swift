import Foundation

/// Labels of the assigned accounts on one Mac. Assignment says nothing
/// about sign-in state or what the account can access.
public enum OrganizationAccounts {
    public static func names(_ owner: BNOrganization, in work: WorkState) -> [String] {
        guard !owner.organizationID.isEmpty,
              work.organizations.filter({ $0.organizationID == owner.organizationID }) == [owner] else { return [] }
        let accounts = work.organizations.flatMap(\.accounts)
        let ids = Dictionary(grouping: accounts, by: \.accountID)
        let labels = Dictionary(grouping: accounts, by: label)
        var result = owner.accounts.compactMap { account -> String? in
            guard !account.accountID.isEmpty, ids[account.accountID]?.count == 1, labels[label(account)]?.count == 1,
                  let agent = AgentKinds.of(id: account.agent), let name = display(account.name) else { return nil }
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

    private static func label(_ account: BNAgentAccount) -> String {
        account.agent + "\0" + account.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private static func display(_ raw: String) -> String? {
        let name = raw.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, name.unicodeScalars.count <= Limits.nameMaxChars, raw.rangeOfCharacter(from: .controlCharacters) == nil,
              name.wholeMatch(of: /[\p{L}\p{M}\p{N} ._@+()'’&-]+/) != nil,
              name.lowercased().firstMatch(of: /(^| )(gh[pousr]_|github_pat_|sk-|xox[a-z]-|bearer )/) == nil
        else { return nil }
        return name
    }
}
