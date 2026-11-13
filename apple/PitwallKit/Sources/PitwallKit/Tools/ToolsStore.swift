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
        notBuilt("A401")
    }
}

/// The servers, sub-agents and devices of one host, as its `host` stream
/// says. It never holds a secret: no message of the stream carries one
/// (CONTRACTS-4.md section 2, "No secret in a result").
@MainActor
public final class ToolsStore {
    /// By `name`, as the host orders them.
    public private(set) var servers: [PWMcpServer] = []
    /// By organization, family, then `name`. Each with an empty `prompt`,
    /// also when the host sent one: the editor reads it with
    /// `read_subagent` (12.2).
    public private(set) var subagents: [PWSubAgent] = []
    /// By `name` with no case.
    public private(set) var devices: [PWDeviceTool] = []

    public init() {}

    /// A reset of the `host` stream: the three lists are replaced by those
    /// of the snapshot (`mcp_servers`, `subagents`, `devices`), put in the
    /// order above, and each `prompt` emptied.
    public func apply(snapshot: PWHostSnapshot) {
        notBuilt("A401")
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
    public func apply(event: PWHostEvent) -> ToolsChange? {
        notBuilt("A401")
    }
}
