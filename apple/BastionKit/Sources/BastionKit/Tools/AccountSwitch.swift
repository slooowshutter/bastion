import Foundation

/// A change on Usage affects every eligible chat in this organization.
public struct AccountSwitch: Equatable, Identifiable, Sendable {
    public let owner: BNOrganization
    public let orders: [String]
    public var id: String { owner.organizationID }
    public var automatic: Bool { ChatAccounts.Change(field: owner.accountChange) == .automatic }
    public var action: String { automatic ? "Switch manually" : "Switch automatically" }

    public init?(_ owner: BNOrganization, in organizations: [BNOrganization]) {
        guard OrganizationAccounts.verified(owner, in: organizations),
              owner.accountChange.isEmpty || ChatAccounts.Change(rawValue: owner.accountChange) != nil,
              owner.accounts.allSatisfy({ OrganizationAccounts.display($0.name) == $0.name }) else { return nil }
        var orders: [String] = []
        for agent in AgentKinds.all where agent.kind == .claude || agent.kind == .codex {
            let names = owner.accounts.filter { $0.agent == agent.id }.map(\.name)
            if names.count > 1 { orders.append(agent.name + " · " + names.joined(separator: " → ")) }
        }
        guard !orders.isEmpty else { return nil }
        self.owner = owner
        self.orders = orders
    }

    public func confirmation(on machine: String) -> String {
        let detail = automatic
            ? "At a limit, the chat will wait for you or a scheduled reset. Starting a new process won’t automatically move it back to an earlier account."
            : "At a limit, eligible chats can continue on another account. When an agent restarts it may return to an earlier account. Changing accounts can require reading the chat again without a cache."
        return "\(owner.name) on \(machine)\n\(orders.joined(separator: "\n"))\n\n\(detail) This won’t change when chats restart after a reset."
    }

    public var request: BNSetAccountChange {
        var next = BNSetAccountChange()
        next.organizationID = id
        next.organizationName = owner.name
        next.createdMs = owner.createdMs
        next.expectedAccounts = owner.accounts
        next.expectedAccountChange = owner.accountChange
        next.accountChange = (automatic ? ChatAccounts.Change.manual : .automatic).rawValue
        return next
    }

    func matches(_ updated: BNOrganization) -> Bool {
        updated.organizationID == id && updated.createdMs == owner.createdMs
            && updated.name.utf8.elementsEqual(owner.name.utf8) && updated.accountChange == request.accountChange
            && updated.accounts.count == owner.accounts.count
            && zip(updated.accounts, owner.accounts).allSatisfy { $0 == $1 && $0.name.utf8.elementsEqual($1.name.utf8) }
    }
}
