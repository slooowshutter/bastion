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

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.account.accountID == rhs.account.accountID && matches(lhs.owner, rhs.owner)
    }

    // Swift string equality alone accepts a different UTF-8 spelling of a name.
    private static func matches(_ owner: BNOrganization, _ expected: BNOrganization) -> Bool {
        owner == expected && owner.name.utf8.elementsEqual(expected.name.utf8)
            && owner.gitName.utf8.elementsEqual(expected.gitName.utf8)
            && owner.gitEmail.utf8.elementsEqual(expected.gitEmail.utf8)
            && owner.gitLoginID.utf8.elementsEqual(expected.gitLoginID.utf8)
            && sameNames(owner.accounts, expected.accounts)
    }

    private static func sameNames(_ accounts: [BNAgentAccount], _ expected: [BNAgentAccount]) -> Bool {
        zip(accounts, expected).allSatisfy { $0.name.utf8.elementsEqual($1.name.utf8) }
    }

    var modeRequest: BNReadClaudeNewChatMode? {
        guard first, owner.createdMs > 0, Int64(exactly: owner.createdMs) != nil,
              owner.unknownFields.data.isEmpty, owner.accounts.allSatisfy({ $0.unknownFields.data.isEmpty }) else { return nil }
        return .with {
            $0.organizationID = owner.organizationID
            $0.organizationName = owner.name
            $0.createdMs = owner.createdMs
            $0.expectedAccounts = owner.accounts
        }
    }

    func matchesMode(_ value: BNClaudeNewChatMode) -> Bool {
        guard value.unknownFields.data.isEmpty, value.hasTarget, value.target == modeRequest,
              value.target.organizationName.utf8.elementsEqual(owner.name.utf8),
              Self.sameNames(value.target.expectedAccounts, owner.accounts),
              let mode = ClaudeModeEditor.Mode(rawValue: value.mode) else { return false }
        return value.revision.isEmpty ? mode == .ordered : BastionID.isValid(value.revision)
    }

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
            + "This turns off Automatic for new chats. Automatic switching at a limit or when the process restarts still uses this order. "
            + "Running chats stay on their current account."
    }

    public func confirmsChange(from previous: Self) -> Bool {
        guard first, account.accountID == previous.account.accountID,
              let expected = Self.preferred(previous.request, in: previous.owner) else { return false }
        return Self.matches(owner, expected)
    }

    public func success(on machine: String) -> String {
        "On \(machine), new Claude chats in \(owner.name) now try \(account.name) first when it has room."
    }

    /// Only Claude slots move. Keep all other agents in their original positions.
    public static func preferred(_ request: BNPreferClaudeAccount, in owner: BNOrganization) -> BNOrganization? {
        guard owner.organizationID == request.organizationID, owner.name.utf8.elementsEqual(request.organizationName.utf8),
              owner.accounts == request.expectedAccounts, sameNames(owner.accounts, request.expectedAccounts),
              let accounts = request.preferredOrder,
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
        guard Self.matches(reply, expected) else {
            throw CommandError(code: .internal, message: "The Mac did not confirm the requested order.")
        }
    }
}
