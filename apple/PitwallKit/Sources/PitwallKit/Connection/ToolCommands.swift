import Foundation

// Card A401. The commands of part 4 that the app sends (CONTRACTS-4.md
// section 2), as calls of a connection. Each one waits for its result over
// any reconnect, as `Connection.run` does. An error of the host is thrown as
// `CommandError`; a result of another kind as `CommandError` with `INTERNAL`.
//
// The app never formats a `PWCommand` into a log or a text: the text form of
// SwiftProtobuf walks every field, and `set_mcp_secret` holds a secret
// (CONTRACTS-4.md section 3). A failure is logged with the name of the
// command only.

extension Connection {
    // MARK: - Outside servers

    /// `upsert_mcp_server`: makes the server, or replaces every field of it
    /// that the client sets. The result is the server as the host keeps it
    /// (state `CONNECTING` or `OFF`).
    public func upsertMcpServer(_ server: PWMcpServer) async throws -> PWMcpServer {
        notBuilt("A401")
    }

    /// `remove_mcp_server`.
    public func removeMcpServer(_ serverID: String) async throws {
        notBuilt("A401")
    }

    /// `set_mcp_secret`. `value` goes into this one command and nowhere
    /// else: it is not kept, logged or put into an error. Empty: the secret
    /// is removed.
    public func setMcpSecret(serverID: String, slot: String, value: String) async throws {
        notBuilt("A401")
    }

    /// `begin_mcp_login` with the port of the app's catcher (8.5 rule 1).
    public func beginMcpLogin(serverID: String, redirectPort: UInt16) async throws -> PWMcpLogin {
        notBuilt("A401")
    }

    /// `finish_mcp_login` with what the catcher read from the redirect.
    public func finishMcpLogin(serverID: String, flowID: String, code: String, state: String, error: String) async throws -> PWMcpServer {
        notBuilt("A401")
    }

    /// `reconnect_mcp_server`.
    public func reconnectMcpServer(_ serverID: String) async throws -> PWMcpServer {
        notBuilt("A401")
    }

    // MARK: - The tool profile

    /// `list_chat_tools`: the rows of the tools panel of a chat (10.4).
    public func listChatTools(_ chatID: String) async throws -> PWChatTools {
        notBuilt("A401")
    }

    /// `set_tool_state`. `workspaceID` empty: the entry of the organization.
    /// `.inherit` removes the entry of that scope.
    public func setToolState(organizationID: String, workspaceID: String, key: String, state: PWToolState) async throws {
        notBuilt("A401")
    }

    // MARK: - Sub-agents

    /// `upsert_subagent`. The result has an empty `prompt`, as the stream.
    public func upsertSubAgent(_ subagent: PWSubAgent) async throws -> PWSubAgent {
        notBuilt("A401")
    }

    /// `remove_subagent`.
    public func removeSubAgent(_ subagentID: String) async throws {
        notBuilt("A401")
    }

    /// `read_subagent`: the sub-agent with its `prompt` (12.2).
    public func readSubAgent(_ subagentID: String) async throws -> PWSubAgent {
        notBuilt("A401")
    }

    // MARK: - The device tool (card A406 calls these)

    /// `register_device` on the connection to a host (14.2 rule 2).
    public func registerDevice(name: String) async throws -> PWDeviceTool {
        notBuilt("A401")
    }

    /// `unregister_device` on the connection to a host.
    public func unregisterDevice() async throws {
        notBuilt("A401")
    }

    /// `answer_device_run`. `result` is set for `RUN_ONCE`, `ALWAYS`,
    /// `ALLOWED_BY_LIST` and `FAILED`, and left out for `nil`.
    public func answerDeviceRun(requestID: String, decision: PWDeviceDecision, result: PWDeviceRunResult?) async throws {
        notBuilt("A401")
    }

    /// `run_device_command`, on the connection to the app's own Local
    /// engine only (14.5).
    public func runDeviceCommand(_ command: String, cwd: String, timeoutS: UInt32) async throws -> PWDeviceRunResult {
        notBuilt("A401")
    }
}
