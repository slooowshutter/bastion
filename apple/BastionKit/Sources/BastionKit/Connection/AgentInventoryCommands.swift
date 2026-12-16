import Foundation

// Card A1202. The commands of what each agent loads (CONTRACTS-12.md 9.2 and
// 9.3), as calls of a connection. Reading Claude can take
// `Limits.inventoryWait`. A switch belongs to one connection only.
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

    /// Match inventory.rs copy_name. Each non-ASCII scalar becomes its own dash.
    static func copyName(_ source: String) -> String? {
        var copy = ""
        for scalar in source.unicodeScalars {
            guard copy.utf8.count < Limits.mcpServerNameMax else { return nil }
            switch scalar {
            case "A"..."Z", "a"..."z", "0"..."9": copy += String(scalar).lowercased()
            default: copy.append("-")
            }
        }
        guard copy.first?.isLetter == true, copy != "bastion" else { return nil }
        return copy
    }
}

extension AgentInventoryKeys {
    var homeServerRequest: BNListAgentInventory? {
        guard workspaceID.isEmpty, BastionID.isValid(organizationID),
              OrganizationAccounts.display(account) == account, !agent.isEmpty,
              let entry = AgentKinds.all.first(where: { $0.builtInID == agent }),
              entry.kind == .claude || entry.kind == .codex || (entry.flavor == "opencode" && account == "a")
        else { return nil }
        return .with {
            $0.agent = agent
            $0.account = account
            $0.organizationID = organizationID
            $0.refresh = true
        }
    }

    private func matches(_ inventory: BNAgentInventory) -> Bool {
        inventory.unknownFields.data.isEmpty && inventory.readMs > 0 && inventory.error.isEmpty
            && inventory.agent.utf8.elementsEqual(agent.utf8)
            && inventory.account.utf8.elementsEqual(account.utf8)
            && inventory.workspaceID.utf8.elementsEqual(workspaceID.utf8)
            && [inventory.servers.count, inventory.plugins.count, inventory.skills.count, inventory.hooks.count]
                .allSatisfy { $0 <= Limits.inventoryItemsMax }
    }

    func canSwitch(_ name: String) -> Bool {
        // A plugin's full name contains colons. Keep that spelling on the wire.
        let display = name.replacingOccurrences(of: ":", with: " ")
        return OrganizationAccounts.display(display) == display
            && [agent, account, organizationID].allSatisfy { !$0.isEmpty }
            && [agent, account, organizationID, workspaceID].allSatisfy {
                $0.rangeOfCharacter(from: .controlCharacters.union(.whitespacesAndNewlines)) == nil
            }
    }

    /// Validate both the displayed Mac row and the authoritative result. Swift
    /// treats canonical equivalents as one row, but the engine uses exact bytes.
    public func containsServer(_ name: String, off: Bool, in inventory: BNAgentInventory) -> Bool {
        guard canSwitch(name), matches(inventory),
              inventory.plugins.allSatisfy({ $0.unknownFields.data.isEmpty }),
              inventory.skills.allSatisfy({ $0.unknownFields.data.isEmpty }),
              inventory.hooks.allSatisfy({ $0.unknownFields.data.isEmpty }) else { return false }
        var names = Set<String>()
        var found = false
        for row in inventory.servers {
            guard row.unknownFields.data.isEmpty, !row.name.isEmpty, row.off == (row.status == "off"),
                  names.insert(row.name.lowercased()).inserted else { return false }
            if row.name.utf8.elementsEqual(name.utf8) {
                found = row.off == off && Self.knownStatus(row.status)
            }
        }
        return found
    }

    private static func knownStatus(_ status: String) -> Bool {
        ["connected", "needs_auth", "failed", "pending", "disabled", "off", "configured"].contains(status)
    }

    /// The inventory also carries paths, diagnostics and plugin details. None
    /// of them are part of the server list a phone is allowed to display.
    func servers(from inventory: BNAgentInventory) -> [BNAgentServer]? {
        guard homeServerRequest != nil, matches(inventory) else { return nil }
        var names = Set<String>()
        var result: [BNAgentServer] = []
        for source in inventory.servers {
            guard let server = Self.projectedServer(source), names.insert(server.name.lowercased()).inserted else { return nil }
            result.append(server)
        }
        return result
    }

    /// The switch can only use the same public fields as the row shown for review.
    static func projectedServer(_ source: BNAgentServer) -> BNAgentServer? {
        guard source.unknownFields.data.isEmpty, OrganizationAccounts.display(source.name) == source.name,
              source.off == (source.status == "off")
        else { return nil }
        var server = BNAgentServer()
        server.name = source.name
        server.status = knownStatus(source.status) ? source.status : "unknown"
        server.off = source.off
        server.inBastion = source.inBastion
        if server.status == "connected" { server.toolCount = source.toolCount }
        if ["stdio", "http", "sse", "claudeai-proxy"].contains(source.transport) {
            server.transport = source.transport
            server.copyable = source.copyable && (source.transport == "stdio" || source.transport == "http")
            if source.transport != "stdio", source.urlHost.utf8.count <= Limits.mcpUrlMaxBytes,
               OrganizationAccounts.display(source.urlHost) != nil,
               source.urlHost.wholeMatch(of: /[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)*/) != nil {
                server.urlHost = source.urlHost
            }
        }
        return server
    }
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
        let reply = try await result(of: .agentInventoryAction(command))
        switch action {
        case .giveToEveryAgent(let name):
            guard case .mcpServer(let server) = reply, let expected = AgentInventoryReply.copyName(name),
                  server.name.utf8.elementsEqual(expected.utf8) else {
                throw CommandError(code: .internal, message: "Bastion could not confirm the copied server. Refresh to check.")
            }
            return .server(server)
        case .signIn:
            guard case .agentSignIn(let signIn) = reply else { throw Self.otherKind }
            return .signIn(signIn)
        default:
            guard case .agentInventory(let inventory) = reply else { throw Self.otherKind }
            return .inventory(inventory)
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
