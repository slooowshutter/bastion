import Foundation

// Card A401. The part 4 state of one host, from its `host` stream: the
// outside MCP servers, the sub-agents and the devices of the device tool.
// CONTRACTS-4.md section 2 (the events and the snapshot fields), 11.3 (when
// the app reads `list_chat_tools` again) and 12.2 (no prompt in the stream).

/// What an event of the `host` stream changed in a `ToolsStore`.
public enum ToolsChange: Equatable, Sendable {
    /// `mcp_server_upserted` or `mcp_server_removed`.
    case servers
    /// `subagent_upserted` or `subagent_removed`.
    case subagents
    /// `device_upserted` or `device_removed`.
    case devices
    /// `phone_upserted` or `phone_removed` (part 26).
    case phones
    /// `tools_changed`. `workspaceID` empty: the entry of the organization
    /// changed, which counts for every workspace of it.
    case tools(organizationID: String, workspaceID: String)

    /// Whether the tools panel of a chat of this organization and workspace
    /// must read `list_chat_tools` again (CONTRACTS-4.md 11.3):
    /// - `.servers`: every chat (a server's state or tools changed).
    /// - `.tools(o, "")`: every chat of the organization `o`.
    /// - `.tools(o, w)`: the chats of the workspace `w` of `o` only.
    /// - `.subagents` and `.devices`: no chat (sub-agents are not rows of
    ///   the panel; `device_run` comes and goes with the next read of a
    ///   server or a tool change).
    public func asksForChat(organizationID: String, workspaceID: String) -> Bool {
        switch self {
        case .servers:
            return true
        case .tools(let organization, let workspace):
            if organizationID != organization { return false }
            return workspace.isEmpty || workspaceID == workspace
        case .subagents, .devices, .phones:
            return false
        }
    }
}

/// The servers, sub-agents and devices of one host, as its `host` stream
/// says. It never holds a secret: no message of the stream carries one
/// (CONTRACTS-4.md section 2, "No secret in a result").
@MainActor
public final class ToolsStore {
    /// By `name`, as the host orders them.
    public private(set) var servers: [BNMcpServer] = []
    /// By organization, family, then `name`. Each with an empty `prompt`,
    /// also when the host sent one: the editor reads it with
    /// `read_subagent` (12.2).
    public private(set) var subagents: [BNSubAgent] = []
    /// By `name` with no case.
    public private(set) var devices: [BNDeviceTool] = []
    /// Part 26: paired phones registered for Phone Bridge, by `name` with no case.
    public private(set) var phones: [BNPhoneBridge] = []

    public init() {}

    /// A reset of the `host` stream: the three lists are replaced by those
    /// of the snapshot (`mcp_servers`, `subagents`, `devices`), put in the
    /// order above, and each `prompt` emptied.
    public func apply(snapshot: BNHostSnapshot) {
        servers = snapshot.mcpServers.sorted { $0.name < $1.name }
        subagents = snapshot.subagents.map(Self.withoutPrompt).sorted(by: Self.subagentOrder)
        devices = snapshot.devices.sorted { $0.name.lowercased() < $1.name.lowercased() }
        phones = snapshot.phones.sorted { $0.name.lowercased() < $1.name.lowercased() }
    }

    /// One event of the `host` stream, in order and with no gap.
    /// - `mcp_server_upserted`: replaces the server with its `server_id`, or
    ///   adds it, and keeps the order. `.servers`.
    /// - `mcp_server_removed`: removes it (no error when it is not there).
    ///   `.servers`.
    /// - `subagent_upserted` and `subagent_removed`: the same for
    ///   `subagent_id`, with the `prompt` emptied. `.subagents`.
    /// - `device_upserted` and `device_removed`: the same for `device_id`.
    ///   `.devices`.
    /// - `tools_changed`: changes no list. `.tools(organizationID:
    ///   workspaceID:)`.
    /// - Any other event: changes nothing, `nil`.
    public func apply(event: BNHostEvent) -> ToolsChange? {
        switch event.event {
        case .mcpServerUpserted(let server):
            upsert(server, in: &servers, by: { $0.serverID }, sortedBy: { $0.name < $1.name })
            return .servers
        case .mcpServerRemoved(let removed):
            servers.removeAll { $0.serverID == removed.id }
            return .servers
        case .subagentUpserted(let subagent):
            upsert(Self.withoutPrompt(subagent), in: &subagents, by: { $0.subagentID }, sortedBy: Self.subagentOrder)
            return .subagents
        case .subagentRemoved(let removed):
            subagents.removeAll { $0.subagentID == removed.id }
            return .subagents
        case .deviceUpserted(let device):
            upsert(device, in: &devices, by: { $0.deviceID }, sortedBy: { $0.name.lowercased() < $1.name.lowercased() })
            return .devices
        case .deviceRemoved(let removed):
            devices.removeAll { $0.deviceID == removed.id }
            return .devices
        case .phoneUpserted(let phone):
            upsert(phone, in: &phones, by: { $0.deviceID }, sortedBy: { $0.name.lowercased() < $1.name.lowercased() })
            return .phones
        case .phoneRemoved(let removed):
            phones.removeAll { $0.deviceID == removed.id }
            return .phones
        case .toolsChanged(let changed):
            return .tools(organizationID: changed.organizationID, workspaceID: changed.workspaceID)
        default:
            return nil
        }
    }

    /// Replaces the item with the same ID, or adds it, then puts the list in
    /// its order (CONTRACTS-4.md section 2).
    private func upsert<T>(_ item: T, in list: inout [T], by id: (T) -> String, sortedBy order: (T, T) -> Bool) {
        if let index = list.firstIndex(where: { id($0) == id(item) }) {
            list[index] = item
        } else {
            list.append(item)
        }
        list.sort(by: order)
    }

    /// The `prompt` of a sub-agent never comes from the `host` stream
    /// (CONTRACTS-4.md 12.2): the editor reads it with `read_subagent`.
    private static func withoutPrompt(_ subagent: BNSubAgent) -> BNSubAgent {
        var subagent = subagent
        subagent.prompt = ""
        return subagent
    }

    /// Organization, then family, then `name`.
    private static func subagentOrder(_ left: BNSubAgent, _ right: BNSubAgent) -> Bool {
        if left.organizationID != right.organizationID { return left.organizationID < right.organizationID }
        if left.family != right.family { return left.family < right.family }
        return left.name < right.name
    }
}
