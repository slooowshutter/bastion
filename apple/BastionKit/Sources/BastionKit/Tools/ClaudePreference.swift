import Foundation

/// The first Claude slot in one organization. This is separate from the
/// account in use by any current chat and from the switch at a limit.
public struct ClaudePreference: UsageLimitPolicy {
    public let owner: BNOrganization
    public let account: BNAgentAccount

    public init?(_ name: String, in organizations: [BNOrganization]) {
        guard let owner = OrganizationAccounts.claudeOwner(of: name, in: organizations),
              let account = owner.accounts.first(where: { $0.agent == AgentKinds.claude.id && $0.name == name })
        else { return nil }
        self.owner = owner
        self.account = account
        guard let preferred = request.preferredOrder, first || preferred != owner.accounts else { return nil }
    }

    public var first: Bool { owner.accounts.first { $0.agent == AgentKinds.claude.id } == account }
    public var automatic: Bool { ChatAccounts.Change(field: owner.accountChange) == .automatic }
    public var action: String { "Use for new chats" }

    public var request: BNPreferClaudeAccount {
        var request = BNPreferClaudeAccount()
        request.organizationID = owner.organizationID
        request.organizationName = owner.name
        request.expectedAccounts = owner.accounts
        request.accountID = account.accountID
        return request
    }

    public func confirmation(on machine: String) -> String {
        "On \(machine), new Claude chats in \(owner.name) will try \(account.name) first when it has room. "
            + "Automatic switching also uses this order at a limit or when the agent process restarts. Running chats stay on their current account."
    }

    /// Only Claude slots move. Keep all other agents in their original positions.
    public static func preferred(_ request: BNPreferClaudeAccount, in owner: BNOrganization) -> BNOrganization? {
        guard owner.organizationID == request.organizationID, owner.name.utf8.elementsEqual(request.organizationName.utf8),
              owner.accounts == request.expectedAccounts, let accounts = request.preferredOrder,
              accounts != request.expectedAccounts else { return nil }
        var result = owner
        result.accounts = accounts
        return result
    }

    public func apply(on connection: Connection, generation: Int) async throws {
        guard let expected = Self.preferred(request, in: owner) else {
            throw CommandError(code: .failedPrecondition, message: "Check the latest Claude account order.")
        }
        let reply = try await connection.preferClaudeAccount(request, generation: generation)
        guard reply == expected, zip(reply.accounts, expected.accounts).allSatisfy({
            $0.name.utf8.elementsEqual($1.name.utf8)
        }) else {
            throw CommandError(code: .internal, message: "The Mac did not confirm the requested order.")
        }
    }
}
