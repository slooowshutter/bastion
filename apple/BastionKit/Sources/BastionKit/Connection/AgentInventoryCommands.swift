import Foundation

// Card A1202. The commands of what each agent loads (CONTRACTS-12.md 9.2 and
// 9.3), as calls of a connection. Each one waits for its result over any
// reconnect, as `Connection.run` does: reading Claude can take
// `Limits.inventoryWait`. An error of the host is thrown as `CommandError`.
//
// The callback address of a sign-in holds the code of the login: it goes
// into `finish_agent_sign_in` and nowhere else (no log, no error text).

/// The four keys of an inventory (CONTRACTS-12.md 9.2): the agent entry, the
/// account, its organization and the folder (a workspace, or empty for the
/// home folder of the host user). Empty `agent`: "claude"; empty `account`:
/// the first of the organization for that agent.
public struct AgentInventoryKeys: Hashable, Sendable {
    public var agent: String
    public var account: String
    public var organizationID: String
    public var workspaceID: String

    public init(agent: String, account: String, organizationID: String, workspaceID: String) {
        self.agent = agent
        self.account = account
        self.organizationID = organizationID
        self.workspaceID = workspaceID
    }
}

/// What `agent_inventory_action` gives (9.3).
public enum AgentInventoryReply: Sendable {
    /// The inventory after the action.
    case inventory(BNAgentInventory)
    /// `sign_in`: the page to open and the flow to finish.
    case signIn(BNAgentSignIn)
    /// `give_to_every_agent`: the new server of Bastion's own list.
    case server(BNMcpServer)
}

extension Connection {
    /// `list_agent_inventory`. `refresh` false: the host may give the last
    /// inventory of the same keys while it is younger than `INVENTORY_FRESH`.
    public func listAgentInventory(_ keys: AgentInventoryKeys, refresh: Bool) async throws -> BNAgentInventory {
        var list = BNListAgentInventory()
        list.agent = keys.agent
        list.account = keys.account
        list.organizationID = keys.organizationID
        list.workspaceID = keys.workspaceID
        list.refresh = refresh
        guard case .agentInventory(let inventory) = try await result(of: .listAgentInventory(list)) else { throw Self.otherKind }
        return inventory
    }

    /// `agent_inventory_action` with the keys it was shown for. `redirectPort`: for `sign_in`, the port of the
    /// app's catcher on 127.0.0.1 (0 when it could not listen).
    public func agentInventoryAction(
        _ keys: AgentInventoryKeys, _ action: BNAgentInventoryAction.OneOf_Action, redirectPort: UInt16 = 0
    ) async throws -> AgentInventoryReply {
        var command = BNAgentInventoryAction()
        command.agent = keys.agent
        command.account = keys.account
        command.organizationID = keys.organizationID
        command.workspaceID = keys.workspaceID
        command.action = action
        command.redirectPort = UInt32(redirectPort)
        switch try await result(of: .agentInventoryAction(command)) {
        case .agentInventory(let inventory): return .inventory(inventory)
        case .agentSignIn(let signIn): return .signIn(signIn)
        case .mcpServer(let server): return .server(server)
        default: throw Self.otherKind
        }
    }

    /// `finish_agent_sign_in`: `callbackURL` is the whole address the browser was sent to.
    public func finishAgentSignIn(flowID: String, callbackURL: String) async throws -> BNAgentInventory {
        var finish = BNFinishAgentSignIn()
        finish.flowID = flowID
        finish.callbackURL = callbackURL
        guard case .agentInventory(let inventory) = try await result(of: .finishAgentSignIn(finish)) else { throw Self.otherKind }
        return inventory
    }
}
